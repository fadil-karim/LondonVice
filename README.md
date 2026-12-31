# LondonVice

A prototype of an original crime game on real London streets. This slice is about
one square kilometre of Soho that can be driven and walked, and later ridden and
flown. It exists to prove that the real map and the handling are fun before a
full game is built on them. "LondonVice" is a working title and will change before anything ships.

The plan and the decisions behind it are in [GAME_BRIEF.md](GAME_BRIEF.md).

## Where it has got to

| Step | What | State |
| --- | --- | --- |
| 1 | The Soho map: streets and outlines from OpenStreetMap, the lie of the land and building heights from the Environment Agency's LiDAR survey | done |
| 2 | The car, a Calder Warden modelled in Blender | **done, waiting to be driven** |
| | On foot: walking, running, and three test weapons at a firing range | **done, waiting to be tried** (asked for early) |
| 3 | The motorbike | not started |
| 4 | The skyline ring, then the helicopter | not started |
| 5 | The Run, then light traffic | not started |

Each vehicle waits for a yes on the one before it.

## Playing a build

Builds for the three systems are made from this repository (see *Making builds*).

**Mac** (Apple Silicon and Intel). Unzip `LondonVice-mac.zip` and drag
`LondonVice.app` into Applications. The app is not signed by a registered
developer, so macOS stops it the first time: open it once, dismiss the warning,
then go to System Settings, Privacy & Security, scroll down and press
**Open Anyway**. If that button does not appear, open Terminal and run
`xattr -dr com.apple.quarantine /Applications/LondonVice.app`.

**Windows.** Unzip and run `LondonVice.exe`. SmartScreen may say it does not
recognise the app: press *More info*, then *Run anyway*.

**Linux.** Unzip and run `./LondonVice.x86_64`.

### Controls

Everything can be changed in the pause menu under *Controls*.

| | Keyboard and mouse | Controller |
| --- | --- | --- |
| Accelerate | W | R2 / RT |
| Brake and reverse | S | L2 / LT |
| Steer | A, D | left stick |
| Handbrake | Space | Cross / A |
| Horn | E | L3 |
| Headlights | H | Circle / B |
| Indicators | Z, X | D-pad left, right |
| Look around | mouse | right stick |
| Look behind | C | R3 |
| Back on the road | R | D-pad down |
| Repair | T | D-pad up |
| Get out (stop first) | F | Triangle / Y |
| Pause, controls, settings | Escape | Options / Menu |
| Handling panel | F1 | Create / View |

### On foot

Press **F** (Triangle / Y) to get out of the car, and again beside it to get
back in. Stand on the firing line to try the weapons: in Soho it is about forty
metres from the start, ahead and to the right in the mouth of Argyll Street; on
the proving ground it is twenty metres to the right of where the car starts.

| | Keyboard and mouse | Controller |
| --- | --- | --- |
| Move | W, A, S, D | left stick |
| Look | mouse | right stick |
| Sprint | Shift | Cross / A |
| Walk | Ctrl | ease the stick |
| Jump | Space | Square / X |
| Aim | right mouse button | L2 / LT |
| Fire | left mouse button | R2 / RT |
| Reload | R | Circle / B |
| Change weapon | mouse wheel, or 1, 2, 3 | D-pad left, right |
| Put the weapon away | H | D-pad down |
| Get in or out | F | Triangle / Y |

The three weapons are made up for this game: the Arlberg P9 pistol, the Volkhov
762 rifle and the Corvara S12 shotgun. Steel plates fall when hit and stand up
again, the paper board keeps its holes, and the far gong rings.

### The handling panel

F1 opens a panel with every number that shapes how the car feels, each with a
slider and a line saying what it does. Changes take effect at once. *Save* writes
them to the handling file (`handling/car.json` when running from source; in a
build, a copy in the game's own folder, whose path the panel shows). *Revert*
goes back to the last save and *Factory* to the numbers the build shipped with.

The *Measure* page fills in 0 to 60, stopping distance, cornering grip, slide
angle and top speed as you drive. The *World* page has road wetness, the hour of
day, repair and a switch to a flat proving ground. The driven wheels (rear,
front or all four) are under *Engine and gearbox*. Rain is in the pause menu
under *Settings*.

The same panel can be pointed at going on foot (pace, weight of a turn, jump)
and at each weapon (rate of fire, kick, spread, reload time and the rest), with
the buttons along its top. Each saves to its own file in `handling/`.

### Measuring the frame rate

Pause, then *Measure the frame rate*. The car drives itself through Soho for a
minute and the result is shown, copied to the clipboard and saved as
`benchmark.txt`.

## Running from source

Install [Godot 4.8](https://godotengine.org/download) (standard build, not .NET),
open `project.godot` and press Play. Physics is Jolt, set in the project.

### Tests

The handling cannot be felt from a terminal, so it is measured. From the project
folder, with `godot` being the Godot 4.8 program:

```
godot --headless --path . --fixed-fps 120 res://tests/run_tests.tscn      # car, walking, weapons and the posed body against their targets
godot --headless --path . --fixed-fps 120 res://tests/run_tests.tscn -- figure   # one suite: car, foot, weapons or figure
godot --headless --path . --fixed-fps 120 res://tests/drive_route.tscn    # Oxford Circus to Cambridge Circus
godot --headless --path . --fixed-fps 120 res://tests/drive_route.tscn -- via=golden_square,soho_square,old_compton_street label=backstreets
godot --headless --path . --fixed-fps 120 res://tests/probe_world.tscn    # what stands in Soho: parked vehicles, the cordon, the range
godot --headless --path . res://tests/check_sound.tscn                    # levels and loop joins of every sound
godot --headless --path . res://tests/check_model.tscn                    # the car model against the physics
godot --headless --path . --fixed-fps 120 res://tests/check_controls.tscn # on foot, played through real key, mouse and controller presses
godot --path . res://tests/shots.tscn -- plan=soho --windowed             # screenshots into out/shots/
```

Run all of them after any change to handling or the map. Targets live in
`tests/handling_targets.json`. In a fresh copy, run `godot --headless --path . --import`
once first so the models are brought into the project. Other screenshot plans
are `car` and `lamps` (add `--track` for the proving ground), `places`, `cordon`,
`wet`, `panel` and `menu`, and on foot `figure`, `moves`, `settle`, `weapons`
(add `weapon=pistol`, `rifle` or `shotgun` for one), `range` and `foot`.
To start the game itself on foot or on the proving ground, add `-- --on-foot`
or `-- --track`.

### The car model

The player's car is our own design, built by a script rather than by hand, so
it can be rebuilt and changed from the numbers in it. It needs Blender 5.2,
either the program or its Python module (`pip install bpy==5.2.5 numpy` on
Python 3.13):

```
python tools/blender/warden.py -- --glb assets/vehicles/warden/warden.glb --blend assets/vehicles/warden/source/warden.blend
python tools/blender/render_checks.py warden out/vehicles front34 chase side top
```

The first writes the model the game loads and a Blender file to open and look
at; the second renders check pictures on the processor, no graphics card
needed. Then run `check_model` above: it measures the model against the
handling file, so the wheels sit where the physics has them and the arches
clear the tyres at full lock.

### The body and the weapons

Built the same way, each by its own script:

```
python tools/blender/figure.py -- --glb assets/characters/pilot/pilot.glb --blend assets/characters/pilot/source/pilot.blend
python tools/blender/weapons.py -- --out assets/weapons
```

The body has a skeleton but no animation: the game poses it every frame
(`src/foot/figure.gd`), planting each foot where it lands and putting the hands
where the weapon is. The `figure` suite measures that, and the `figure`,
`settle` and `weapons` screenshot plans show it from every side.

### Making builds

Install the 4.8 export templates from the Godot editor (*Editor, Manage Export
Templates*), then:

```
godot --headless --path . --export-release "macOS"   builds/LondonVice-mac.zip
godot --headless --path . --export-release "Windows" builds/windows/LondonVice.exe
godot --headless --path . --export-release "Linux"   builds/linux/LondonVice.x86_64
```

## What is where

| Folder | What |
| --- | --- |
| `src/` | The game: `core` (start-up, input, settings), `vehicles`, `foot`, `weapons`, `world`, `camera`, `ui`, `audio`, `dev` (autopilot and frame-rate test) |
| `handling/` | One file of numbers per vehicle, one for going on foot and one per weapon |
| `map_data/` | The map: downloads in `raw/`, what the game loads in `built/`. Third-party data, kept apart from the code. See [map_data/README.md](map_data/README.md) |
| `assets/` | The models (vehicles, the body, weapons), each made by a script in `tools/blender/` |
| `tools/` | The scripts that build the map (`map/`) and the models (`blender/`) |
| `tests/` | Handling, walking, weapon, route and world checks, and the screenshot plans |
| `prompt text/` | The request and reply behind the version in service |

## Credits and licences

Street layout and building outlines © OpenStreetMap contributors, under the Open
Database Licence. Built with Godot Engine. Every third-party part and its licence
is listed in [CREDITS.md](CREDITS.md) and on the *Credits and licences* page of
the pause menu.

The game itself is original: title, characters, vehicles, weapons, brands, signs,
sounds and all code. Street names and building shapes are real; shop and venue names
are stripped from the map when it is built.
