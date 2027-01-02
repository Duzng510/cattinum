//! XDG path resolution. A socket path is resolved here, never concatenated at a call site.

use std::env;
use std::fs;
use std::io;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

/// The directory the daemon's own files live under, inside `$XDG_RUNTIME_DIR`.
pub const APP_DIR: &str = "cattinum";

/// The socket name inside that directory.
pub const SOCKET_NAME: &str = "core.sock";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Runtime {
    app_dir: PathBuf,
}

impl Runtime {
    /// Reads `$XDG_RUNTIME_DIR` with no fallback to a world-writable stand-in: a socket anyone can
    /// reach is a socket anyone can connect to.
    pub fn resolve() -> Result<Self, String> {
        let base =
            env::var("XDG_RUNTIME_DIR").map_err(|_| "XDG_RUNTIME_DIR is unset".to_owned())?;
        if base.is_empty() {
            return Err("XDG_RUNTIME_DIR is empty".to_owned());
        }
        let base = PathBuf::from(base);
        if !base.is_absolute() {
            return Err(format!(
                "XDG_RUNTIME_DIR is not an absolute path: {}",
                base.display()
            ));
        }
        Ok(Self {
            app_dir: base.join(APP_DIR),
        })
    }

    pub fn socket_path(&self) -> PathBuf {
        self.app_dir.join(SOCKET_NAME)
    }

    /// Creates the socket directory `0700` and returns it. An existing entry that is a symlink, or
    /// one that group or other may write to, is refused instead of taken over: a leftover under a
    /// runtime path is not ours to chmod.
    pub fn ensure_socket_dir(&self) -> io::Result<PathBuf> {
        match fs::symlink_metadata(&self.app_dir) {
            Ok(meta) if meta.file_type().is_symlink() => {
                return Err(refused(&self.app_dir, "a symlink"))
            }
            Ok(meta) if !meta.is_dir() => return Err(refused(&self.app_dir, "not a directory")),
            Ok(meta) => {
                if meta.permissions().mode() & 0o022 != 0 {
                    return Err(refused(&self.app_dir, "writable by group or other"));
                }
                if meta.permissions().mode() & 0o777 != 0o700 {
                    fs::set_permissions(&self.app_dir, fs::Permissions::from_mode(0o700))?;
                }
            }
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                fs::create_dir_all(&self.app_dir)?;
                fs::set_permissions(&self.app_dir, fs::Permissions::from_mode(0o700))?;
            }
            Err(err) => return Err(err),
        }
        Ok(self.app_dir.clone())
    }
}

fn refused(path: &Path, why: &str) -> io::Error {
    io::Error::new(
        io::ErrorKind::PermissionDenied,
        format!("refusing to use {} — it is {why}", path.display()),
    )
}
