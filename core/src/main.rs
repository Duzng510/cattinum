//! Command line entry point: the theme generator and the desktop bus daemon.

use std::path::PathBuf;
use std::process::ExitCode;

use cattinum_core::{env, render, server, theme};

const USAGE: &str = concat!(
    "usage: cattinum-core theme render [--root DIR]\n",
    "       cattinum-core theme check [--root DIR]\n",
    "       cattinum-core daemon [--stdout]\n",
);

/// Returned by `theme check` when generated files no longer match the theme source.
const EXIT_STALE: u8 = 4;

#[derive(Debug, PartialEq, Eq)]
enum Command {
    Render,
    Check,
    Daemon { stdio: bool },
}

fn main() -> ExitCode {
    ExitCode::from(run(std::env::args().skip(1).collect()))
}

fn run(args: Vec<String>) -> u8 {
    let (command, root) = match parse(args) {
        Ok(parsed) => parsed,
        Err(message) => {
            eprintln!("cattinum-core: {message}");
            eprint!("{USAGE}");
            return 1;
        }
    };
    if let Command::Daemon { stdio } = command {
        return daemon(stdio);
    }
    let theme = match theme::Theme::load(&root) {
        Ok(loaded) => loaded,
        Err(error) => {
            eprintln!("cattinum-core: {error}");
            return 1;
        }
    };
    match command {
        Command::Render => match render::write(&root, &theme) {
            Ok(written) => {
                for path in written {
                    println!("{path}");
                }
                0
            }
            Err(error) => {
                eprintln!("cattinum-core: {error}");
                1
            }
        },
        Command::Check => match render::stale(&root, &theme) {
            Ok(stale) if stale.is_empty() => {
                println!("theme in sync");
                0
            }
            Ok(stale) => {
                for path in stale {
                    eprintln!("stale: {path}");
                }
                EXIT_STALE
            }
            Err(error) => {
                eprintln!("cattinum-core: {error}");
                1
            }
        },
        Command::Daemon { .. } => unreachable!("handled above"),
    }
}

/// `daemon --stdout` speaks NDJSON on the pipes; `daemon` serves `$XDG_RUNTIME_DIR/cattinum/core.sock`.
fn daemon(stdio: bool) -> u8 {
    let outcome = if stdio {
        server::run(server::Endpoint::Stdio)
    } else {
        match env::Runtime::resolve() {
            Ok(runtime) => server::run(server::Endpoint::Socket { runtime: &runtime }),
            Err(message) => Err(std::io::Error::other(message)),
        }
    };
    match outcome {
        Ok(()) => 0,
        Err(error) => {
            eprintln!("cattinum-core: {error}");
            1
        }
    }
}

fn parse(args: Vec<String>) -> Result<(Command, PathBuf), String> {
    let mut iter = args.into_iter();
    let root = PathBuf::from(".");
    match iter.next().as_deref() {
        Some("theme") => parse_theme(iter, root),
        Some("daemon") => parse_daemon(iter),
        Some(other) => Err(format!("expected `theme` or `daemon`, found '{other}'")),
        None => Err("missing a subcommand".to_owned()),
    }
}

fn parse_theme(
    mut iter: impl Iterator<Item = String>,
    mut root: PathBuf,
) -> Result<(Command, PathBuf), String> {
    let command = match iter.next().as_deref() {
        Some("render") => Command::Render,
        Some("check") => Command::Check,
        Some(other) => return Err(format!("unknown theme subcommand '{other}'")),
        None => return Err("missing a theme subcommand".to_owned()),
    };
    while let Some(flag) = iter.next() {
        if flag != "--root" {
            return Err(format!("unknown flag '{flag}'"));
        }
        let value = iter
            .next()
            .ok_or_else(|| "'--root' needs a directory".to_owned())?;
        root = PathBuf::from(value);
    }
    Ok((command, root))
}

fn parse_daemon(iter: impl Iterator<Item = String>) -> Result<(Command, PathBuf), String> {
    // `--stdout` may be repeated; any other flag belongs to a row that has not been written.
    let mut stdio = false;
    for flag in iter {
        if flag == "--stdout" {
            stdio = true;
        } else {
            return Err(format!("unknown daemon flag '{flag}'"));
        }
    }
    Ok((Command::Daemon { stdio }, PathBuf::from(".")))
}
