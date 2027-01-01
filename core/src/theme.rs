//! Typed reader for the theme source, the one file every colour in the shell comes from.

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::path::Path;

use serde::Deserialize;

/// Theme source, relative to the repository root.
pub const THEME_PATH: &str = "theme/catppuccin-mocha.toml";

/// The profile names the shell ships; the theme source must carry exactly these.
pub const PROFILES: [&str; 2] = ["beauty", "eco"];

/// The sixteen terminal colour slots, in the order a terminal numbers them.
pub const ANSI_SLOTS: [&str; 16] = [
    "black",
    "red",
    "green",
    "yellow",
    "blue",
    "purple",
    "cyan",
    "white",
    "bright_black",
    "bright_red",
    "bright_green",
    "bright_yellow",
    "bright_blue",
    "bright_purple",
    "bright_cyan",
    "bright_white",
];

/// Why a theme source could not be turned into a usable `Theme`.
#[derive(Debug)]
pub enum ThemeError {
    Unreadable(String),
    Syntax(String),
    Schema(String),
}

impl fmt::Display for ThemeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Unreadable(reason) => write!(f, "theme source unreadable: {reason}"),
            Self::Syntax(reason) => write!(f, "theme source is not valid toml: {reason}"),
            Self::Schema(reason) => write!(f, "theme source rejected: {reason}"),
        }
    }
}

impl std::error::Error for ThemeError {}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Theme {
    pub meta: Meta,
    pub palette: BTreeMap<String, String>,
    pub semantic: BTreeMap<String, String>,
    pub appearance: Appearance,
    pub font: Font,
    pub animation: Animation,
    pub profile: BTreeMap<String, Profile>,
    pub terminal: Terminal,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Meta {
    pub name: String,
    pub upstream: String,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Appearance {
    pub layout: String,
    pub gaps_in: i64,
    pub gaps_out: i64,
    pub border_size: i64,
    pub rounding: i64,
    pub rounding_power: i64,
    pub preserve_split: bool,
    pub colors: BTreeMap<String, ColorRef>,
}

/// A palette entry plus the two hex digits of alpha to dress it in.
#[derive(Deserialize, Debug, Clone)]
#[serde(deny_unknown_fields)]
pub struct ColorRef {
    pub palette: String,
    pub alpha: String,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Font {
    pub ui: String,
    pub mono: String,
    pub ui_size: i64,
    pub mono_size: i64,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Animation {
    pub curve: BTreeMap<String, Curve>,
    pub leaf: Vec<Leaf>,
}

#[derive(Deserialize, Debug, Clone)]
#[serde(tag = "type", deny_unknown_fields)]
pub enum Curve {
    #[serde(rename = "bezier")]
    Bezier { points: Vec<[f64; 2]> },
    #[serde(rename = "spring")]
    Spring {
        mass: f64,
        stiffness: f64,
        damping: f64,
    },
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Leaf {
    pub leaf: String,
    pub speed: f64,
    pub curve: String,
    pub style: Option<String>,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Profile {
    pub animations: bool,
    pub blur: Blur,
    pub shadow: Shadow,
    pub opacity: Opacity,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Blur {
    pub enabled: bool,
    pub size: i64,
    pub passes: i64,
    pub vibrancy: f64,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Shadow {
    pub enabled: bool,
    pub range: i64,
    pub render_power: i64,
    pub color: ColorRef,
}

#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Opacity {
    pub active: f64,
    pub inactive: f64,
}

/// What the terminal trio needs that no other surface does: which palette entry
/// fills each ANSI slot, and how much air the prompt gets.
#[derive(Deserialize, Debug)]
#[serde(deny_unknown_fields)]
pub struct Terminal {
    pub padding_x: i64,
    pub padding_y: i64,
    pub ansi: BTreeMap<String, String>,
}

impl Theme {
    /// Read and validate the theme source below `root`.
    ///
    /// # Errors
    ///
    /// Returns `ThemeError::Unreadable` if the file is absent or not UTF-8,
    /// `ThemeError::Syntax` if toml parsing fails, and `ThemeError::Schema`
    /// if a parsed theme breaks a rule checked by `validate`.
    pub fn load(root: &Path) -> Result<Self, ThemeError> {
        let path = root.join(THEME_PATH);
        let text = fs::read_to_string(&path)
            .map_err(|e| ThemeError::Unreadable(format!("{}: {e}", path.display())))?;
        Self::parse(&text)
    }

    /// Parse and validate theme source text.
    ///
    /// # Errors
    ///
    /// Returns `ThemeError::Syntax` or `ThemeError::Schema` as `load` does.
    pub fn parse(text: &str) -> Result<Self, ThemeError> {
        let theme: Self = toml::from_str(text).map_err(|e| ThemeError::Syntax(e.to_string()))?;
        theme.validate()?;
        Ok(theme)
    }

    /// Refuse a theme that would generate a broken or non-deterministic tree.
    ///
    /// # Errors
    ///
    /// Returns `ThemeError::Schema` naming the first rule broken.
    pub fn validate(&self) -> Result<(), ThemeError> {
        if self.palette.is_empty() {
            return Err(schema("palette is empty"));
        }
        for (name, hex) in &self.palette {
            if !is_hex6(hex) {
                return Err(schema(&format!(
                    "palette.{name} must be a lowercase six-digit hex colour"
                )));
            }
        }
        for (role, name) in &self.semantic {
            if !self.palette.contains_key(name) {
                return Err(schema(&format!(
                    "semantic.{role} points at palette entry '{name}' which does not exist"
                )));
            }
        }
        if self.appearance.layout.is_empty() {
            return Err(schema("appearance.layout is empty"));
        }
        for (name, value) in [
            ("gaps_in", self.appearance.gaps_in),
            ("gaps_out", self.appearance.gaps_out),
            ("border_size", self.appearance.border_size),
            ("rounding", self.appearance.rounding),
        ] {
            if value < 0 {
                return Err(schema(&format!("appearance.{name} is negative")));
            }
        }
        if self.appearance.colors.is_empty() {
            return Err(schema("appearance.colors is empty"));
        }
        for (name, color) in &self.appearance.colors {
            self.check_color(&format!("appearance.colors.{name}"), color)?;
        }
        for (name, value) in [
            ("ui_size", self.font.ui_size),
            ("mono_size", self.font.mono_size),
        ] {
            if value <= 0 {
                return Err(schema(&format!("font.{name} must be positive")));
            }
        }
        if self.font.ui.is_empty() || self.font.mono.is_empty() {
            return Err(schema("font.ui and font.mono must be named"));
        }
        if self.animation.curve.is_empty() || self.animation.leaf.is_empty() {
            return Err(schema("animation needs at least one curve and one leaf"));
        }
        for (name, curve) in &self.animation.curve {
            match curve {
                Curve::Bezier { points } => {
                    if points.len() != 2 {
                        return Err(schema(&format!(
                            "animation.curve.{name} needs exactly two control points"
                        )));
                    }
                }
                Curve::Spring {
                    mass,
                    stiffness,
                    damping,
                } => {
                    if *mass <= 0.0 || *stiffness <= 0.0 || *damping <= 0.0 {
                        return Err(schema(&format!(
                            "animation.curve.{name} spring values must be positive"
                        )));
                    }
                }
            }
        }
        let mut seen: Vec<&str> = Vec::with_capacity(self.animation.leaf.len());
        for leaf in &self.animation.leaf {
            if !self.animation.curve.contains_key(&leaf.curve) {
                return Err(schema(&format!(
                    "animation leaf '{}' references curve '{}' which does not exist",
                    leaf.leaf, leaf.curve
                )));
            }
            if leaf.speed <= 0.0 {
                return Err(schema(&format!(
                    "animation leaf '{}' needs a positive speed",
                    leaf.leaf
                )));
            }
            if seen.contains(&leaf.leaf.as_str()) {
                return Err(schema(&format!(
                    "animation leaf '{}' is declared twice",
                    leaf.leaf
                )));
            }
            seen.push(&leaf.leaf);
        }
        let names: Vec<&str> = self.profile.keys().map(String::as_str).collect();
        if names != PROFILES {
            return Err(schema(&format!(
                "profile must declare exactly {} and {}",
                PROFILES[0], PROFILES[1]
            )));
        }
        for (name, profile) in &self.profile {
            if profile.blur.size < 0 || profile.blur.passes < 0 {
                return Err(schema(&format!(
                    "profile.{name} blur size/passes is negative"
                )));
            }
            if profile.shadow.range < 0 {
                return Err(schema(&format!("profile.{name} shadow range is negative")));
            }
            self.check_color(
                &format!("profile.{name} shadow color"),
                &profile.shadow.color,
            )?;
            for (key, value) in [
                ("opacity.active", profile.opacity.active),
                ("opacity.inactive", profile.opacity.inactive),
                ("blur.vibrancy", profile.blur.vibrancy),
            ] {
                if !(0.0..=1.0).contains(&value) {
                    return Err(schema(&format!(
                        "profile.{name} {key} must sit between 0.0 and 1.0"
                    )));
                }
            }
        }
        if self.terminal.ansi.len() != ANSI_SLOTS.len() {
            let got: Vec<&str> = self.terminal.ansi.keys().map(String::as_str).collect();
            return Err(schema(&format!(
                "terminal.ansi must declare exactly the {} slots ({}), found {}",
                ANSI_SLOTS.len(),
                ANSI_SLOTS.join(", "),
                got.join(", ")
            )));
        }
        for slot in ANSI_SLOTS {
            let Some(name) = self.terminal.ansi.get(slot) else {
                return Err(schema(&format!(
                    "terminal.ansi is missing the slot '{slot}'"
                )));
            };
            if !self.palette.contains_key(name) {
                return Err(schema(&format!(
                    "terminal.ansi.{slot} points at palette entry '{name}' which does not exist"
                )));
            }
        }
        for (name, value) in [
            ("padding_x", self.terminal.padding_x),
            ("padding_y", self.terminal.padding_y),
        ] {
            if value < 0 {
                return Err(schema(&format!("terminal.{name} is negative")));
            }
        }
        Ok(())
    }

    /// `rgba` string Hyprland and QML both accept, e.g. `rgba(1e1e2eff)`.
    ///
    /// # Errors
    ///
    /// Returns `ThemeError::Schema` if the reference names a missing palette entry.
    pub fn rgba(&self, color: &ColorRef) -> Result<String, ThemeError> {
        self.check_color(&format!("color reference '{}'", color.palette), color)?;
        let hex = self
            .palette
            .get(&color.palette)
            .ok_or_else(|| schema(&format!("palette entry '{}' is missing", color.palette)))?;
        Ok(format!("rgba({}{})", &hex[1..], color.alpha))
    }

    fn check_color(&self, what: &str, color: &ColorRef) -> Result<(), ThemeError> {
        if !self.palette.contains_key(&color.palette) {
            return Err(schema(&format!(
                "{what} points at palette entry '{}' which does not exist",
                color.palette
            )));
        }
        if !is_hex2(&color.alpha) {
            return Err(schema(&format!(
                "{what} alpha must be two lowercase hex digits"
            )));
        }
        Ok(())
    }
}

fn is_hex6(value: &str) -> bool {
    value.len() == 7 && value.starts_with('#') && value[1..].chars().all(is_lower_hex)
}

fn is_hex2(value: &str) -> bool {
    value.len() == 2 && value.chars().all(is_lower_hex)
}

fn is_lower_hex(c: char) -> bool {
    c.is_ascii_digit() || ('a'..='f').contains(&c)
}

fn schema(reason: &str) -> ThemeError {
    ThemeError::Schema(reason.to_owned())
}
