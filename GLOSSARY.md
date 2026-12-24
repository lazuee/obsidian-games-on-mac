# Obsidian Games on Mac

Sets up a patched CrossOver Wine on Apple silicon to run ROS: Origin through
the Obsidian Games launcher.

## Language

**Locations**:
Where one user's install lives: their home folder, the support folder (holding
the bottle, the shared data, settings and the ready marker), the logs, the
cache, and the macOS cache folder that the game's Metal shaders share with
other apps.
_Avoid_: Paths, bottle (for the whole set)

**Bottle**:
The app bundle in the support folder that holds the engine, the prefix and the
game's Wine apps.
_Avoid_: Install, Wine folder

**Engine**:
The CrossOver Wine build in the bottle, with the project's patched components
installed over it.
_Avoid_: Wine (alone), runtime

**Prefix**:
The Windows environment inside the bottle. The game and launcher run from it,
through links to the shared data.
_Avoid_: Wine prefix (when unambiguous), drive

**Shared data**:
What outlives the engine and its prefix: the launcher's account in `data/`, the
game in `game/` and Wine's registry files in `registry/`, all in the support
folder. The prefix only links to them.
_Avoid_: Launcher data (for the game), profile (for the whole set)

**Build**:
The app this process runs from: its version, the prebuilt files, patches and
resources it ships, its helper, whether it is a checkout, and the environment
it was started with. The Installer is given one beside the Locations.
_Avoid_: Paths (for the value), payload

**Launch plan**:
A named way the Bottle starts Wine: the game setup, the launcher, booting the
Prefix, or a registry write. Each plan knows its own environment.
_Avoid_: command (for the plan), Wine call
