//! The daemon as the shell will run it: `cattinum-core daemon [--stdout]`, start to finish.
//!
//! These tests drive the real binary, so they cover what a unit test cannot — that the process
//! reaches its stop conditions, unlinks its socket, and leaves nothing behind.

use std::fs;
use std::io::{Read, Write};
use std::os::unix::fs::{FileTypeExt, PermissionsExt};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const BIN: &str = env!("CARGO_BIN_EXE_cattinum-core");
const DEADLINE: Duration = Duration::from_secs(10);
const SOCKET: &str = "cattinum/core.sock";

/// A daemon we started, plus the private runtime directory it was given. Both are taken back on drop,
/// so a failing assertion cannot leave a process or a socket on the machine.
struct Started {
    child: Option<Child>,
    runtime: PathBuf,
    pid: u32,
}

impl Started {
    fn signal(&self, name: &str) {
        let status = Command::new("/bin/sh")
            .args(["-c", &format!("kill -{name} {}", self.pid)])
            .status()
            .expect("kill is reachable through sh");
        assert!(status.success(), "sending {name} to {}", self.pid);
    }

    /// Waits for the exit a signal should cause and returns the daemon's own output. Taking the child
    /// out also tells `Drop` the pid is no longer ours to touch; the runtime directory stays until the
    /// test that owns this guard ends, so a caller can still inspect what the daemon left behind.
    fn stop_and_wait(&mut self, name: &str) -> std::process::Output {
        self.signal(name);
        let child = self.child.take().expect("the daemon is still ours");
        child
            .wait_with_output()
            .unwrap_or_else(|err| panic!("waiting for {} after {name}: {err}", self.pid))
    }

    /// The unclean stop: no handler runs, so whatever cleanup the daemon owes has to be owed by the
    /// next start instead.
    fn kill_and_wait(&mut self) -> std::process::Output {
        self.stop_and_wait("KILL")
    }

    fn socket(&self) -> PathBuf {
        self.runtime.join(SOCKET)
    }

    fn connect(&self) -> UnixStream {
        let stream = UnixStream::connect(self.socket()).expect("the daemon accepts a connection");
        stream
            .set_read_timeout(Some(DEADLINE))
            .expect("read timeout");
        stream
    }

    fn is_running(&mut self) -> bool {
        match self.child.as_mut().expect("the daemon is ours").try_wait() {
            Ok(None) => true,
            Ok(Some(status)) => panic!("the daemon exited on its own: {status}"),
            Err(err) => panic!("waiting on the daemon: {err}"),
        }
    }
}

impl Drop for Started {
    fn drop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = Command::new("/bin/sh")
                .args(["-c", &format!("kill -TERM {}", self.pid)])
                .status();
            let _ = child.wait();
        }
        let _ = fs::remove_dir_all(&self.runtime);
    }
}

fn unique_tag() -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{}-{}", std::process::id(), nanos)
}

/// A runtime directory of the shape `$XDG_RUNTIME_DIR` is expected to have: absolute and private.
fn sandbox(name: &str) -> PathBuf {
    let root = std::env::temp_dir().join(format!("cattinum-daemon-{}-{name}", unique_tag()));
    fs::create_dir_all(&root).expect("runtime sandbox");
    fs::set_permissions(&root, fs::Permissions::from_mode(0o700)).expect("sandbox 0700");
    root
}

fn wait_until<F: FnMut() -> bool>(what: &str, mut probe: F) {
    let started = Instant::now();
    while !probe() {
        if started.elapsed() > DEADLINE {
            panic!("timed out waiting for {what}");
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn spawn_daemon(runtime: &Path) -> Started {
    spawn_daemon_until(runtime, |socket| socket.exists())
}

/// `ready` says when the daemon whose socket file we are waiting for is the one we just started,
/// which a stale-socket run cannot answer with a plain existence check.
fn spawn_daemon_until(runtime: &Path, ready: impl Fn(&Path) -> bool) -> Started {
    let child = Command::new(BIN)
        .arg("daemon")
        .env("XDG_RUNTIME_DIR", runtime)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("the daemon binary runs");
    let pid = child.id();
    let socket = runtime.join(SOCKET);
    wait_until("a daemon of its own", || ready(&socket));
    Started {
        child: Some(child),
        runtime: runtime.to_path_buf(),
        pid,
    }
}

fn read_lines(stream: &mut UnixStream, want: usize) -> String {
    let mut text = String::new();
    let mut buf = [0u8; 8 * 1024];
    while text.matches('\n').count() < want {
        let read = stream.read(&mut buf).expect("the daemon answers");
        assert_ne!(read, 0, "the daemon closed the connection early");
        text.push_str(std::str::from_utf8(&buf[..read]).expect("utf8"));
    }
    text
}

fn conversation(mut stream: UnixStream) -> String {
    stream
        .write_all(
            b"{\"type\":\"hello\",\"id\":1}\n{\"type\":\"snapshot\",\"id\":\"s\"}\nnope\n{\"type\":\"nope\",\"id\":9}\n",
        )
        .expect("send");
    stream.flush().expect("flush");
    read_lines(&mut stream, 4)
}

#[test]
fn stdio_answers_every_frame_then_exits_when_stdin_closes() {
    let mut child = Command::new(BIN)
        .args(["daemon", "--stdout"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("the daemon binary runs");
    let pid = child.id();
    {
        let stdin = child.stdin.as_mut().expect("piped stdin");
        stdin
            .write_all(
                b"{\"type\":\"hello\",\"id\":1}\n{\"type\":\"snapshot\",\"id\":\"s\"}\nnope\n{\"type\":\"nope\",\"id\":9}\n\n",
            )
            .expect("write requests");
        stdin.flush().expect("flush");
    }
    drop(child.stdin.take());
    let out = child.wait_with_output().expect("wait for the daemon");
    assert!(
        out.status.success(),
        "EOF on stdin stops the daemon: {}",
        String::from_utf8_lossy(&out.stderr)
    );

    let text = String::from_utf8(out.stdout).expect("utf8");
    let lines: Vec<&str> = text.trim_end().split('\n').collect();
    assert_eq!(lines.len(), 5, "{text}");
    assert!(lines[0].contains(r#""reply":{"hello""#), "{}", lines[0]);
    assert!(lines[0].contains("\"mode\":\"stdio\""), "{}", lines[0]);
    assert!(
        lines[1].contains(&format!("\"pid\":{pid},")),
        "the snapshot names the daemon's own pid: {}",
        lines[1]
    );
    assert!(
        !lines[1].contains("\"socket\""),
        "stdio has no socket to name: {}",
        lines[1]
    );
    assert!(
        lines[2].contains("\"code\":\"parse_error\""),
        "{}",
        lines[2]
    );
    assert!(
        lines[3].contains("\"code\":\"unknown_type\""),
        "{}",
        lines[3]
    );
    assert!(
        lines[4].contains("\"code\":\"parse_error\""),
        "{}",
        lines[4]
    );
    assert!(text.ends_with('\n'), "every frame is newline-terminated");
}

#[test]
fn an_over_cap_frame_is_refused_without_dropping_the_connection() {
    let mut child = Command::new(BIN)
        .args(["daemon", "--stdout"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("the daemon binary runs");
    let mut stdin = child.stdin.take().expect("piped stdin");
    // One byte over the cap, terminated by hand: the run is refused whether the daemon sees it in one
    // read or many, and the peer after it must still be served.
    stdin
        .write_all(&vec![b'x'; 64 * 1024 + 1])
        .expect("write the flood");
    stdin.write_all(b"\n").expect("terminate the flood");
    stdin
        .write_all(b"{\"type\":\"hello\",\"id\":\"after\"}\n")
        .expect("write after the flood");
    stdin.flush().expect("flush");
    drop(stdin);

    let out = child.wait_with_output().expect("wait");
    assert!(out.status.success(), "the run still ends on EOF");
    let text = String::from_utf8(out.stdout).expect("utf8");
    let lines: Vec<&str> = text.trim_end().split('\n').collect();
    assert_eq!(lines.len(), 2, "{text}");
    assert!(
        lines[0].contains("\"code\":\"frame_too_long\""),
        "{}",
        lines[0]
    );
    assert!(
        lines[1].contains(r#""id":"after""#),
        "the peer is still served after a refusal: {}",
        lines[1]
    );
}

#[test]
fn the_socket_is_private_and_named_as_documented() {
    let runtime = sandbox("socket");
    let daemon = spawn_daemon(&runtime);
    let path = daemon.socket();
    assert!(
        fs::symlink_metadata(&path)
            .expect("socket metadata")
            .file_type()
            .is_socket(),
        "{} is a socket",
        path.display()
    );
    let mode = fs::metadata(runtime.join("cattinum"))
        .expect("app dir")
        .permissions()
        .mode();
    assert_eq!(mode & 0o777, 0o700, "the app dir must stay private");

    let out = conversation(daemon.connect());
    assert!(out.contains("\"mode\":\"socket\""), "{out}");
    assert!(
        out.contains(&format!(r#""socket":"{}""#, path.display())),
        "the snapshot names its own socket: {out}"
    );
    assert!(
        out.contains(r#""clients":1"#),
        "the one live peer is counted: {out}"
    );
}

#[test]
fn a_client_hanging_up_does_not_take_the_daemon_with_it() {
    let runtime = sandbox("hangup");
    let daemon = spawn_daemon(&runtime);
    drop(daemon.connect());
    let out = conversation(daemon.connect());
    assert!(out.contains(r#""reply":{"hello""#), "{out}");
}

#[test]
fn sigterm_and_sigint_stop_on_the_same_path() {
    for signal in ["TERM", "INT"] {
        let runtime = sandbox("stop");
        let mut daemon = spawn_daemon(&runtime);
        let socket = daemon.socket();
        conversation(daemon.connect());
        let out = daemon.stop_and_wait(signal);
        assert!(
            out.status.success(),
            "{signal} exits 0: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(!socket.exists(), "{signal} leaves core.sock behind");
    }
}

#[test]
fn a_socket_left_by_a_killed_daemon_does_not_block_the_next_start() {
    let runtime = sandbox("stale");
    let mut first = spawn_daemon(&runtime);
    let socket = first.socket();
    conversation(first.connect());
    let killed = first.kill_and_wait();
    assert!(
        !killed.status.success(),
        "SIGKILL leaves no exit status to honour"
    );
    assert!(
        socket.exists(),
        "the killed daemon had no chance to unlink its socket"
    );
    // Existence proves nothing here — the name already exists. An inode is no better: measured on
    // this filesystem (ext4), five corpse→takeover cycles reused inode 8265907 every single time,
    // so waiting for a different number can never finish. A *live listener* is the fact that
    // distinguishes the new daemon from the corpse, and `connect` answers it the same way
    // `bind_fresh` does: a corpse is refused, the daemon that took the name is not.
    let daemon = spawn_daemon_until(&runtime, |path| UnixStream::connect(path).is_ok());
    let out = conversation(daemon.connect());
    assert!(out.contains(r#""reply":{"snapshot""#), "{out}");
}

#[test]
fn a_running_daemon_holds_the_bus_from_a_second_one() {
    let runtime = sandbox("double");
    let mut first = spawn_daemon(&runtime);
    let second = Command::new(BIN)
        .arg("daemon")
        .env("XDG_RUNTIME_DIR", &runtime)
        .stdin(Stdio::null())
        .output()
        .expect("the second daemon runs");
    assert!(
        !second.status.success(),
        "a second daemon must refuse, not take over the bus"
    );
    assert!(
        String::from_utf8_lossy(&second.stderr).contains("held by a running daemon"),
        "{}",
        String::from_utf8_lossy(&second.stderr)
    );
    assert!(
        first.is_running(),
        "the refusal must not disturb the live daemon"
    );
    let out = conversation(first.connect());
    assert!(out.contains(r#""reply":{"hello""#), "{out}");
}

#[test]
fn a_daemon_without_a_runtime_directory_refuses_to_guess() {
    let out = Command::new(BIN)
        .arg("daemon")
        .env_remove("XDG_RUNTIME_DIR")
        .stdin(Stdio::null())
        .output()
        .expect("the daemon binary runs");
    assert!(
        !out.status.success(),
        "an unset runtime dir is not guessed at"
    );
    assert!(
        String::from_utf8_lossy(&out.stderr).contains("XDG_RUNTIME_DIR"),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
}

#[test]
fn an_unknown_daemon_flag_is_refused_with_the_usage() {
    let out = Command::new(BIN)
        .args(["daemon", "--sideways"])
        .output()
        .expect("the daemon binary runs");
    assert!(!out.status.success());
    let text = String::from_utf8_lossy(&out.stderr);
    assert!(text.contains("unknown daemon flag"), "{text}");
    assert!(text.contains("daemon [--stdout]"), "{text}");
}
