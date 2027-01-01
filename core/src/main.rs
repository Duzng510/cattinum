//! Command line entry point. Only the theme generator runs today; the daemon joins later.

use std::path::PathBuf;
use std::process::ExitCode;

use cattinum_core::{render, theme};

const USAGE: &str = concat!(
    "usage: cattinum-core theme render [--root DIR]\n",
    "       cattinum-core theme check [--root DIR]\n",
);

/// Returned by `theme check` when generated files no longer match the theme source.
const EXIT_STALE: u8 = 4;

#[derive(Debug, PartialEq, Eq)]
enum Command {
    Render,
    Check,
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
    }
}

fn parse(args: Vec<String>) -> Result<(Command, PathBuf), String> {
    let mut iter = args.into_iter();
    if iter.next().as_deref() != Some("theme") {
        return Err("expected the `theme` subcommand".to_owned());
    }
    let command = match iter.next().as_deref() {
        Some("render") => Command::Render,
        Some("check") => Command::Check,
        Some(other) => return Err(format!("unknown theme subcommand '{other}'")),
        None => return Err("missing a theme subcommand".to_owned()),
    };
    let mut root = PathBuf::from(".");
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
