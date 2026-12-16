/// The launcher's Check for Updates… opens a copy of the app that shows only Sparkle.
@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains(Updater.flag) { Updater.run() } else { ObsidianGamesApp.main() }
    }
}
