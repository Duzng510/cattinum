pragma Singleton

// The generated palette is a plain QtObject, so QML reaches it through this singleton instead of an
// instance threaded through every component. Threading it would make a delegate read an id from the
// outer component, which is the unqualified access qmllint warns about.
// Theme.qml is generated: change theme/catppuccin-mocha.toml, never a name used here.
Theme {
}
