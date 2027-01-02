//! The contract the theme generator must hold: same source in, same bytes out, and any
//! drift between source and generated tree is reported rather than ignored.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use cattinum_core::{render, theme};

/// The files the renderer owns, in the order it reports them.
const GENERATED: [&str; 10] = [
    "hypr/config/animations.lua",
    "hypr/config/appearance.lua",
    "hypr/config/profiles/beauty.lua",
    "hypr/config/profiles/eco.lua",
    "quickshell/theme/Theme.qml",
    "terminal/fastfetch/cattinum.jsonc",
    "terminal/ghostty/config",
    "terminal/ghostty/profiles/beauty.conf",
    "terminal/ghostty/profiles/eco.conf",
    "terminal/starship.toml",
];

const RGBA: &str = "rgba(";

fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("core sits directly under the repo root")
        .to_path_buf()
}

fn loaded_theme() -> theme::Theme {
    theme::Theme::load(&repo_root()).expect("the shipped theme source parses and validates")
}

/// A throwaway tree holding only the theme source, so a test can generate into it freely.
fn sandbox(name: &str) -> PathBuf {
    let root = std::env::temp_dir().join(format!("cattinum-theme-{}-{name}", unique_tag()));
    fs::create_dir_all(root.join("theme")).expect("sandbox theme dir");
    fs::copy(
        repo_root().join(theme::THEME_PATH),
        root.join(theme::THEME_PATH),
    )
    .expect("sandbox theme source");
    root
}

fn unique_tag() -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{}-{}", std::process::id(), nanos)
}

fn cleanup(root: &Path) {
    let _ = fs::remove_dir_all(root);
}

fn owned_paths(theme: &theme::Theme) -> Vec<String> {
    render::outputs(theme)
        .expect("render")
        .keys()
        .cloned()
        .collect()
}

#[test]
fn rendering_twice_yields_the_same_bytes() {
    let theme = loaded_theme();
    let first = render::outputs(&theme).expect("first render");
    let second = render::outputs(&theme).expect("second render");
    assert_eq!(first, second, "two renders of one source must match");
    assert_eq!(
        owned_paths(&theme),
        GENERATED
            .iter()
            .map(|p| (*p).to_owned())
            .collect::<Vec<String>>(),
        "the renderer must own exactly the generated files, in path order"
    );
}

#[test]
fn every_output_ends_with_a_single_newline() {
    let theme = loaded_theme();
    for (path, text) in render::outputs(&theme).expect("render") {
        assert!(text.ends_with('\n'), "{path} has no trailing newline");
        assert!(!text.ends_with("\n\n"), "{path} ends with a blank line");
        assert!(!text.contains('\r'), "{path} carries a CR");
    }
}

#[test]
fn write_lands_exactly_the_owned_files() {
    let root = sandbox("write");
    let theme = loaded_theme();
    let written = render::write(&root, &theme).expect("write into sandbox");
    assert_eq!(written, owned_paths(&theme));
    for path in &GENERATED {
        assert!(root.join(path).is_file(), "{path} was not written");
    }
    assert!(render::stale(&root, &theme).expect("fresh tree").is_empty());
    cleanup(&root);
}

#[test]
fn the_repo_tree_is_in_sync_with_its_theme_source() {
    let theme = loaded_theme();
    let stale = render::stale(&repo_root(), &theme).expect("compare tracked tree");
    assert_eq!(
        stale,
        Vec::<String>::new(),
        "generated files drifted: {stale:?}"
    );
}

#[test]
fn a_hand_edited_generated_file_is_caught() {
    let root = sandbox("mutated");
    let theme = loaded_theme();
    render::write(&root, &theme).expect("seed sandbox");
    let target = root.join("hypr/config/appearance.lua");
    let text = fs::read_to_string(&target).expect("generated file");
    fs::write(&target, text.replacen("gaps_in", "gaps_inn", 1)).expect("plant drift");
    assert_eq!(
        render::stale(&root, &theme).expect("scan sandbox"),
        vec!["hypr/config/appearance.lua".to_owned()]
    );
    cleanup(&root);
}

#[test]
fn a_missing_generated_file_is_caught() {
    let root = sandbox("missing");
    let theme = loaded_theme();
    render::write(&root, &theme).expect("seed sandbox");
    fs::remove_file(root.join("quickshell/theme/Theme.qml")).expect("delete generated file");
    assert_eq!(
        render::stale(&root, &theme).expect("scan sandbox"),
        vec!["quickshell/theme/Theme.qml".to_owned()]
    );
    cleanup(&root);
}

#[test]
fn an_unowned_profile_file_is_caught() {
    let root = sandbox("extra-profile");
    let theme = loaded_theme();
    render::write(&root, &theme).expect("seed sandbox");
    fs::write(
        root.join("hypr/config/profiles/lunar.lua"),
        "hl.config({})\n",
    )
    .expect("plant file");
    assert_eq!(
        render::stale(&root, &theme).expect("scan sandbox"),
        vec!["hypr/config/profiles/lunar.lua".to_owned()]
    );
    cleanup(&root);
}

#[test]
fn a_theme_only_tree_reports_every_file_stale() {
    let root = sandbox("unrendered");
    let theme = loaded_theme();
    assert_eq!(
        render::stale(&root, &theme).expect("scan sandbox"),
        GENERATED
            .iter()
            .map(|p| (*p).to_owned())
            .collect::<Vec<String>>()
    );
    cleanup(&root);
}

#[test]
fn no_lua_output_carries_a_bare_hex_literal() {
    let theme = loaded_theme();
    let outputs = render::outputs(&theme).expect("render");
    for (path, text) in &outputs {
        if !path.ends_with(".lua") {
            continue;
        }
        assert!(!text.contains('#'), "{path} hard-codes a colour");
        for colour in colours_in(text) {
            let hex = &colour[RGBA.len()..colour.len() - 1];
            assert!(
                theme.palette.values().any(|known| known[1..] == hex[..6]),
                "{path} emits rgba({hex}) whose base is not a palette entry"
            );
            assert!(
                hex[6..]
                    .chars()
                    .all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)),
                "{path} emits rgba({hex}) with a non-lowercase-hex alpha"
            );
        }
    }
}

/// Every `rgba(` token in the generated text, found without a regex crate.
fn colours_in(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut rest = text;
    while let Some(at) = rest.find("rgba(") {
        let tail = &rest[at + RGBA.len()..];
        match tail.find(')') {
            Some(end) => {
                found.push(rest[at..at + RGBA.len() + end + 1].to_owned());
                rest = &tail[end + 1..];
            }
            None => break,
        }
    }
    found
}

#[test]
fn the_qml_output_carries_every_palette_entry_and_role() {
    let theme = loaded_theme();
    let qml = render::outputs(&theme)
        .expect("render")
        .remove("quickshell/theme/Theme.qml")
        .expect("qml output");
    for (name, hex) in &theme.palette {
        assert!(
            qml.contains(&format!("readonly property color {name}: \"{hex}\"")),
            "Theme.qml is missing palette entry {name}"
        );
    }
    for (role, name) in &theme.semantic {
        let hex = &theme.palette[name];
        // A role that names its own palette entry is carried by the palette line itself, so the
        // assertion asks for the declaration rather than the annotated one.
        assert!(
            qml.contains(&format!("readonly property color {role}: \"{hex}\"")),
            "Theme.qml is missing semantic role {role}"
        );
    }
    assert!(qml.contains(&format!(
        "readonly property string uiFont: \"{}\"",
        theme.font.ui
    )));
}

#[test]
fn the_qml_output_declares_each_property_once() {
    let theme = loaded_theme();
    let qml = render::outputs(&theme)
        .expect("render")
        .remove("quickshell/theme/Theme.qml")
        .expect("qml output");
    // Qt reports a repeated property name in one QtObject and lets the later binding win, which
    // makes the palette block and the role block disagree in silence.
    let mut names: Vec<&str> = Vec::new();
    for line in qml.lines() {
        for prefix in [
            "    readonly property color ",
            "    readonly property string ",
            "    readonly property int ",
        ] {
            if let Some(rest) = line.strip_prefix(prefix) {
                names.push(rest.split(':').next().unwrap_or(""));
            }
        }
    }
    let total = names.len();
    names.sort_unstable();
    names.dedup();
    assert_eq!(
        total,
        names.len(),
        "Theme.qml declares a property name more than once"
    );
}

#[test]
fn the_ghostty_output_carries_the_palette_in_slot_order() {
    let theme = loaded_theme();
    let outputs = render::outputs(&theme).expect("render");
    let config = outputs
        .get("terminal/ghostty/config")
        .expect("ghostty config output");
    for (index, slot) in theme::ANSI_SLOTS.iter().enumerate() {
        let hex = &theme.palette[&theme.terminal.ansi[*slot]];
        assert!(
            config.contains(&format!("palette = {index}={hex}")),
            "ghostty config does not fill ANSI slot {slot} with {hex}"
        );
    }
    assert_eq!(
        config.matches("palette = ").count(),
        theme::ANSI_SLOTS.len(),
        "ghostty config must carry one line per ANSI slot and nothing else"
    );
    assert!(config.contains(&format!("font-family = {}", theme.font.mono)));
    assert!(config.contains(&format!("font-size = {}", theme.font.mono_size)));
    assert!(config.contains(&format!("window-padding-x = {}", theme.terminal.padding_x)));
    assert!(config.contains(&format!("window-padding-y = {}", theme.terminal.padding_y)));
}

#[test]
fn each_ghostty_profile_carries_only_its_own_opacity() {
    let theme = loaded_theme();
    let outputs = render::outputs(&theme).expect("render");
    for name in theme::PROFILES {
        let text = outputs
            .get(&format!("terminal/ghostty/profiles/{name}.conf"))
            .expect("ghostty profile output");
        let settings: Vec<&str> = text
            .lines()
            .filter(|line| !line.starts_with('#') && !line.trim().is_empty())
            .collect();
        assert_eq!(
            settings.len(),
            1,
            "profile {name} must carry exactly one setting, found {settings:?}"
        );
        assert!(
            settings[0].starts_with("background-opacity"),
            "profile {name} carries {settings:?} instead of background-opacity"
        );
        let value = settings[0]
            .split_once('=')
            .expect("key and value")
            .1
            .trim()
            .parse::<f64>()
            .expect("a parseable opacity");
        assert_eq!(value, theme.profile[name].opacity.active);
    }
}

#[test]
fn the_starship_output_spells_out_roles_and_references_nothing_else() {
    let theme = loaded_theme();
    let text = render::outputs(&theme)
        .expect("render")
        .remove("terminal/starship.toml")
        .expect("starship output");
    assert!(text.contains("palette = \"cattinum\""));
    for (role, entry) in &theme.semantic {
        assert!(
            text.contains(&format!("{role} = \"{}\"", theme.palette[entry])),
            "starship palette block is missing role {role}"
        );
    }
    let refs = palette_refs(&text);
    assert!(
        refs.len() >= 4,
        "the prompt must actually reference the palette"
    );
    for reference in &refs {
        assert!(
            theme.semantic.contains_key(reference),
            "starship references cattinum.{reference} which is not a semantic role"
        );
    }
}

/// Every `cattinum.<name>` reference in the generated starship file.
fn palette_refs(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut rest = text;
    while let Some(at) = rest.find("cattinum.") {
        let tail = &rest[at + "cattinum.".len()..];
        let name: String = tail
            .chars()
            .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
            .collect();
        if !name.is_empty() {
            found.push(name.clone());
        }
        rest = &tail[name.len()..];
    }
    found
}

/// Every `#rrggbb` literal in a generated file, found without a regex crate.
fn hex_literals(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut rest = text;
    while let Some(at) = rest.find('#') {
        let tail = &rest[at + 1..];
        let hex: String = tail
            .chars()
            .take_while(|c| c.is_ascii_digit() || ('a'..='f').contains(c))
            .collect();
        if hex.len() == 6 {
            found.push(format!("#{hex}"));
            rest = &tail[6..];
        } else {
            rest = tail;
        }
    }
    found
}

#[test]
fn no_generated_terminal_file_carries_a_colour_outside_the_palette() {
    let theme = loaded_theme();
    let outputs = render::outputs(&theme).expect("render");
    let mut checked = 0usize;
    for (path, text) in &outputs {
        if !path.starts_with("terminal/") {
            continue;
        }
        for hex in hex_literals(text) {
            assert!(
                theme.palette.values().any(|known| *known == hex),
                "{path} carries {hex} which the theme source does not declare"
            );
            checked += 1;
        }
    }
    assert!(
        checked > theme::ANSI_SLOTS.len(),
        "the terminal trio emitted {checked} colour literals, so nothing was checked"
    );
}

#[test]
fn the_fastfetch_output_binds_its_colours_to_roles() {
    let theme = loaded_theme();
    let text = render::outputs(&theme)
        .expect("render")
        .remove("terminal/fastfetch/cattinum.jsonc")
        .expect("fastfetch output");
    for role in ["accent", "accent_alt", "overlay"] {
        let hex = &theme.palette[&theme.semantic[role]];
        assert!(
            text.contains(&format!("\"{hex}\"")),
            "fastfetch config lost the {role} colour {hex}"
        );
    }
    assert!(
        text.contains("\"modules\""),
        "fastfetch config has no modules"
    );
    for module in ["title", "os", "kernel", "uptime", "shell", "memory"] {
        assert!(
            text.contains(&format!("\"{module}\"")),
            "fastfetch config dropped the {module} module"
        );
    }
}

#[test]
fn an_unowned_terminal_profile_file_is_caught() {
    let root = sandbox("extra-terminal-profile");
    let theme = loaded_theme();
    render::write(&root, &theme).expect("seed sandbox");
    fs::write(
        root.join("terminal/ghostty/profiles/lunar.conf"),
        "background-opacity = 1.0\n",
    )
    .expect("plant file");
    assert_eq!(
        render::stale(&root, &theme).expect("scan sandbox"),
        vec!["terminal/ghostty/profiles/lunar.conf".to_owned()]
    );
    cleanup(&root);
}

#[test]
fn the_cli_renders_then_reports_a_fresh_tree() {
    let core = env!("CARGO_BIN_EXE_cattinum-core");
    let root = sandbox("cli");
    let render = Command::new(core)
        .args(["theme", "render", "--root"])
        .arg(&root)
        .output()
        .expect("run the renderer");
    assert!(
        render.status.success(),
        "render failed: {}",
        String::from_utf8_lossy(&render.stderr)
    );
    assert_eq!(
        String::from_utf8_lossy(&render.stdout).lines().count(),
        GENERATED.len(),
        "render must print one line per generated file"
    );
    let fresh = Command::new(core)
        .args(["theme", "check", "--root"])
        .arg(&root)
        .output()
        .expect("run the checker");
    assert_eq!(fresh.status.code(), Some(0), "a fresh tree must exit 0");

    fs::write(root.join("hypr/config/animations.lua"), "-- edited\n").expect("plant drift");
    let stale = Command::new(core)
        .args(["theme", "check", "--root"])
        .arg(&root)
        .output()
        .expect("run the checker");
    assert_eq!(stale.status.code(), Some(4), "a stale tree must exit 4");
    assert_eq!(
        String::from_utf8_lossy(&stale.stderr).trim(),
        "stale: hypr/config/animations.lua"
    );
    cleanup(&root);
}

#[test]
fn the_cli_refuses_bad_arguments_and_an_absent_theme() {
    let core = env!("CARGO_BIN_EXE_cattinum-core");
    let missing = Command::new(core)
        .args(["theme", "check", "--root"])
        .arg(std::env::temp_dir().join(format!("cattinum-no-theme-{}", unique_tag())))
        .output()
        .expect("run the checker");
    assert_eq!(missing.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&missing.stderr).contains("theme source unreadable"));

    let bad_sub = Command::new(core)
        .args(["theme", "deploy"])
        .output()
        .expect("run the cli");
    assert_eq!(bad_sub.status.code(), Some(1));

    let bad_flag = Command::new(core)
        .args(["theme", "check", "--force"])
        .output()
        .expect("run the cli");
    assert_eq!(bad_flag.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&bad_flag.stderr).contains("usage:"));
}

#[test]
fn the_schema_refuses_a_theme_that_would_generate_a_broken_tree() {
    let source = fs::read_to_string(repo_root().join(theme::THEME_PATH)).expect("theme source");
    let cases: [(&str, String, &str); 14] = [
        (
            "uppercase-hex palette entry",
            source.replacen("#cba6f7", "#CBA6F7", 1),
            "lowercase six-digit hex",
        ),
        (
            "colour pointing at a missing palette entry",
            source.replacen("lavender", "moonstone", 1),
            "does not exist",
        ),
        ("negative gap", source.replacen("gaps_in = 6", "gaps_in = -6", 1), "is negative"),
        ("zero font size", source.replacen("ui_size = 11", "ui_size = 0", 1), "must be positive"),
        (
            "bezier with three control points",
            source.replacen("points = [[0.25, 1.0], [0.5, 1.0]]", "points = [[0.25, 1.0], [0.5, 1.0], [0.75, 0.5]]", 1),
            "exactly two control points",
        ),
        (
            "leaf pointing at a missing curve",
            source.replacen("curve = \"ease_out\"", "curve = \"ease_sideways\"", 1),
            "does not exist",
        ),
        ("opacity above 1.0", source.replacen("active = 0.97", "active = 1.5", 1), "between 0.0 and 1.0"),
        (
            "a third profile",
            source.replacen(
                "[profile.eco]",
                "[profile.parity]\nanimations = true\nblur = { enabled = false, size = 3, passes = 1, vibrancy = 0.1 }\nshadow = { enabled = false, range = 4, render_power = 3, color = { palette = \"crust\", alpha = \"cc\" } }\nopacity = { active = 1.0, inactive = 1.0 }\n\n[profile.eco]",
                1,
            ),
            "declare exactly beauty and eco",
        ),
        ("a stray key", source.replacen("gaps_out = 12", "gaps_out = 12\ngaps_diagonal = 3", 1), "gaps_diagonal"),
        ("a missing table", source.replacen("[semantic]", "[typography]", 1), "semantic"),
        (
            "an ANSI slot pointing at a missing palette entry",
            source.replacen("bright_white = \"subtext1\"", "bright_white = \"moonstone\"", 1),
            "terminal.ansi.bright_white points at palette entry 'moonstone'",
        ),
        (
            "a dropped ANSI slot",
            source.replacen("bright_cyan = \"teal\"\n", "", 1),
            "must declare exactly",
        ),
        (
            "an ANSI slot under the wrong name",
            source.replacen("bright_cyan", "bright_teal", 1),
            "missing the slot 'bright_cyan'",
        ),
        (
            "negative terminal padding",
            source.replacen("padding_x = 8", "padding_x = -8", 1),
            "terminal.padding_x is negative",
        ),
    ];
    for (label, mutated, needle) in cases {
        assert_ne!(mutated, source, "mutation for {label} did not apply");
        let error = match theme::Theme::parse(&mutated) {
            Ok(_) => panic!("theme source with {label} was accepted"),
            Err(error) => error,
        };
        let message = error.to_string();
        assert!(
            message.contains(needle),
            "theme source with {label} failed for the wrong reason: {message}"
        );
    }
}
