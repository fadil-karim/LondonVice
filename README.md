# LondonVice

A prototype of an original crime game on real London streets. This slice is
central London, about seventy square kilometres of it, that can be driven and
walked, and later ridden and flown. It exists to prove that the real map and the
handling are fun before a full game is built on them. "LondonVice" is a working
title and will change before anything ships.

The map runs from Kilburn, Notting Hill Gate and Earl's Court in the west to
Bethnal Green, Whitechapel and Bermondsey in the east, and from Swiss Cottage,
Camden Town and Islington in the north to Chelsea, Vauxhall, the Oval and
Camberwell Road in the south: 9.7 km by 7.2 km, with Hyde Park, Kensington
Gardens, Regent's Park and Primrose Hill whole inside it and the Thames and
every road bridge from Battersea to the Tower.

The plan and the decisions behind it are in [GAME_BRIEF.md](GAME_BRIEF.md).

## Where it has got to

| Step | What | State |
| --- | --- | --- |
| 1 | The map: streets and outlines from OpenStreetMap, the lie of the land and building heights from the Environment Agency's LiDAR survey. First a square kilometre of Soho, now central London, loaded round the player as they go | done |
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

Everything can be changed in the pause menu under *Controls*. The controller
column gives a PlayStation pad's name first and an Xbox pad's second; on screen
the game uses the names of whichever controller is in your hands.

| | Keyboard and mouse | Controller |
| --- | --- | --- |
| Accelerate | W | R2 / RT |
| Brake and reverse | S | L2 / LT |
| Steer | A, D | left stick |
| Handbrake | Space | Cross / A |
| Horn | E | L3 / LS (click the left stick) |
| Headlights | H | Circle / B |
| Indicators | Z, X | D-pad left, right |
| Look around | mouse | right stick |
| Look behind | C | R3 / RS (click the right stick) |
| Back on the road | R | D-pad down |
| Repair | T | D-pad up |
| Get out (stop first) | F | Triangle / Y |
| Pause, controls, settings | Escape | Options / Menu |
| Handling panel | F1 | Create (Share on a DualShock 4) / View |
| In the menus | arrow keys, Enter, Escape | D-pad or left stick, Cross / A to choose, Circle / B to go back |

### Getting about

The game starts at Oxford Circus, and the far corners of the map are ten
minutes' drive away or more. *Go to a place* in the pause menu puts you down in the car at
any of 39 named places: the Soho ones, junctions such as Marble Arch, Hyde Park
Corner, King's Cross and the Elephant and Castle, Hyde Park and Regent's Park,
and every road bridge over the river. The corner map shows
north at the top and names the street you are in.

Every road out of the map is taped off, most of the wide ones with a patrol car
in front of the tape, and the streets can be seen carrying on beyond. The tape
is where you stop. Where roads meet right on the edge of the map the junction is left
outside, and the streets into it are taped a little way back. A footpath or a
stretch of open ground that leads out has no tape: a wall you cannot see stops
you a little further on. Drive or walk into deep water and you are put back on
dry land.

### On foot

Press **F** (Triangle / Y) to get out of the car, and again beside it to get
back in. Stand on the firing line to try the weapons: in London it is about
forty metres from the start, ahead and to the right in the mouth of Argyll
Street; on the proving ground it is twenty metres to the right of where the car
starts.

| | Keyboard and mouse | Controller |
| --- | --- | --- |
| Move | W, A, S, D | left stick |
| Look | mouse | right stick |
| Sprint | hold Shift | click L3 / LS, or hold it down |
| Walk | Ctrl | ease the stick |
| Jump | Space | Cross / A |
| Aim | right mouse button | L2 / LT |
| Fire | left mouse button | R2 / RT |
| Reload | R | Circle / B |
| Choose a weapon | hold Tab, move the mouse, let go | hold L1 / LB, point the right stick, let go |
| Draw it, put it away | tap Tab (H also puts it away) | tap L1 / LB |
| Next, previous weapon | mouse wheel, or 1, 2, 3 | D-pad right, left |
| Get in or out | F | Triangle / Y |

One click of the left stick and the sprint carries on by itself. It ends when
you ease the stick off, click again or bring a weapon up to aim.

Holding the weapons button brings up a compass card with a plate for each thing
you can carry, empty hands included. The world runs slowly while it is up, and
does not stop. Point the needle and let go.

The three weapons are made up for this game: the Arlberg P9 pistol, the Volkhov
762 rifle and the Corvara S12 shotgun. Steel plates fall when hit and stand up
again, the paper board keeps its holes, and the far gong rings.

### Controllers

A controller the system recognises works as soon as it is plugged in, by cable
or without: PlayStation pads from the DualShock 3 through the DualShock 4 to the
DualSense and DualSense Edge, Xbox 360, Xbox One and Xbox Series pads, the
Switch Pro controller and Joy-Cons, pads other makers build for those consoles,
and the usual PC pads. The
buttons are named on screen as they are on the controller in your hands, by
where they sit: the bottom button jumps on all of them, whatever letter is
printed on it. About 590 controllers are known by their USB numbers, so a
PlayStation-style pad from another maker still reads Cross and Circle; one the
table does not hold is told by its name, and failing that is named like an Xbox
pad. With several plugged in, the one you touched last is the one in use. Pull
out the one in use and the game pauses.

The DualShock 4 and the DualSense need nothing installed on Windows, a Mac or
Linux, by cable or by Bluetooth: the controller library inside the engine reads
both itself. To pair one, hold its PS button and Share (Create on the DualSense)
until the light flashes, then pick it in the system's Bluetooth list. The game
is driven, walked and its menus worked with both in `tests/check_controls.tscn`.

The menus are worked from the controller as well: the D-pad or the left stick
moves, the bottom button chooses and the right one goes back, and a control is
changed by choosing it and pressing what it should be. A trigger has to be
pulled about a sixth of the way before it aims or fires, so a finger resting on
it does neither; the accelerator and the brake answer from the first of their
travel.

*Controls* in the pause menu has three layouts for the controller. **Standard**
is the table above. **Classic** sprints while the bottom button is held and
jumps on the left one. **Left-handed** swaps the two sticks, the two triggers,
the two shoulder buttons and the two stick clicks. Any single control can still
be changed after choosing one.

Something with buttons and axes that the system has no layout for (an old pad,
a wheel, a flight stick) does nothing until it is set up, so a pedal at rest
cannot hold the accelerator down. Pause, open *Controls*, press a button on it,
then choose a control and press the button or move the stick for it. A trigger
or pedal that rests at one end of its travel is read over the whole of it. The
menus themselves stay with the keyboard and mouse for such a device.

Things to know:

- **DualShock 3 on Windows.** Windows has no driver of its own for it. It needs
  one such as [DsHidMini](https://github.com/nefarius/DsHidMini), or the game
  started through Steam with PlayStation controller support switched on.
- **Mac.** The DualSense and the DualShock 4 are read by the controller
  library's own drivers, with the system's own support for them behind that.
  macOS itself supports Xbox One and Series pads over Bluetooth and the Switch
  Pro controller. The library has its own driver for the DualShock 3, switched
  on by default on a Mac. A wired Xbox 360 pad depends on the system: it may
  need a driver, or not work at all. None of that has been checked on a Mac.
- **Tools that stand in for a controller.** Nothing such as DS4Windows is
  needed. One that shows the game an Xbox-style copy of the pad beside the real
  one gives it two controllers pressing the same things, so every press would
  arrive twice: close it, or switch on its option that hides the real one.
- **Linux** reads the DualShock 3 through its own driver.
- **The first two PlayStations' pads** need a USB adaptor. If the system has a
  layout for the adaptor, the pad works at once, with PlayStation names where
  the adaptor says what it is and Xbox-style ones where it does not. If not, set
  it up by pressing, as above.
- **Steam.** Started through Steam with Steam Input on, the controller reaches
  the game through Steam, and the names on screen may be Xbox ones whatever is
  plugged in.
- **A pad the game has wrong.** The controller library the engine uses (SDL)
  reads a mapping from the `SDL_GAMECONTROLLERCONFIG` environment variable when
  the game starts.
- **Rumble, the DualSense's triggers and its touchpad** are not used yet.

None of this has been tried on a real controller: the machine the game is built
on has none. `tests/check_controls.tscn` plays it with made-up controllers of
each kind, described to the game as the system describes real ones, and their
buttons and sticks sent as the events real ones make.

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
godot --headless --path . --fixed-fps 120 res://tests/drive_route.tscn -- route=west   # one of the seven drives in tests/routes.json
godot --headless --path . --fixed-fps 120 res://tests/probe_world.tscn    # what stands in London: parked vehicles, the cordon, the range, every named place
godot --headless --path . res://tests/check_sound.tscn                    # levels and loop joins of every sound
godot --headless --path . res://tests/check_model.tscn                    # the car model against the physics
godot --headless --path . --fixed-fps 120 res://tests/check_controls.tscn # played through real key, mouse and controller presses
godot --path . res://tests/shots.tscn -- plan=soho --windowed             # screenshots into out/shots/
```

Run all of them after any change to handling or the map. Targets live in
`tests/handling_targets.json`. In a fresh copy, run `godot --headless --path . --import`
once first so the models are brought into the project.

The seven drives are `main` and `backstreets` through Soho and five across the
rest of the map, 31 km between them: `west` (Marble Arch, Hyde Park, the King's
Road, Chelsea Bridge), `south` (over Westminster Bridge to the Elephant and
Castle), `north` (over Blackfriars Bridge to King's Cross), `embankment`
(Parliament Square to Tower Bridge) and `parks` (Regent's Park to Aldwych). The
world probe goes to every tile at the edge of the map and to every named place,
and takes about a minute.

Other screenshot plans are `car` and `lamps` (add `--track` for the proving
ground), `places` (add `only=tower_bridge,kings_cross` for some of them, and
`plan_view` for a picture from straight overhead with north at the top), `far`,
`cordon` (add `at=x,z;x,z` for the closures nearest those spots), `wet`, `panel`
and `menu`, and on foot `figure`, `moves`, `settle`,
`weapons` (add `weapon=pistol`, `rifle` or `shotgun` for one), `range` and
`foot`. To start the game itself on foot or on the proving ground, add
`-- --on-foot` or `-- --track`.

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
| `map_data/` | The map: where it came from in `raw/`, what the game loads in `built/` (about 125 MB). Third-party data, kept apart from the code. See [map_data/README.md](map_data/README.md) |
| `assets/` | The models (vehicles, the body, weapons), each made by a script in `tools/blender/` |
| `tools/` | The scripts that build the map (`map/`) and the models (`blender/`) |
| `tests/` | Handling, walking, weapon, route, world and control checks, and the screenshot plans |
| `prompt text/` | The request and reply behind the version in service |

## Credits and licences

Street layout and building outlines © OpenStreetMap contributors, under the Open
Database Licence. Built with Godot Engine. Every third-party part and its licence
is listed in [CREDITS.md](CREDITS.md) and on the *Credits and licences* page of
the pause menu.

The game itself is original: title, characters, vehicles, weapons, brands, signs,
sounds and all code. Street names and building shapes are real; shop and venue names
are stripped from the map when it is built.
