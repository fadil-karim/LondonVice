# LondonVice: game brief

Agreed by interview, 25 December 2026. "LondonVice" is a codename: it reads as a nod to Vice City and Miami Vice, so it changes before anything ships.

## The full game

A crime game in present-day London, built at true scale from open map data. You play a grounded police helicopter pilot who knows exactly how London hunts a car from above and now works for the other side. The feeling is getting away clean: nerves, not firepower. The tone is dry and deadpan, crime played straight while London's everyday absurdity leaks in. The map comes in two sizes: wheels get a detailed core from Soho down to the Thames and over the bridges to the South Bank, roughly 3 km², and the helicopter gets all of central London around it as plain blocks. The screen stays quiet: a corner map drawn like a street-atlas page, each street's name as you turn into it, and one slim instrument strip in the air. Police react to how you drive. Heat climbs in stages but belongs to the vehicle's number plate, not to you, so swapping vehicles unseen is how you lose it.

## In this slice

- **Map.** About 1 km² of Soho: real street names and building footprints from OpenStreetMap, heights from Environment Agency LiDAR, roads with pavements. Shop names stripped; every brand, sign and badge invented. Oxford Street, Regent Street, Shaftesbury Avenue and Charing Cross Road get the most care. A police cordon closes the exits; beyond it a 2 km ring of plain blocks, Thames included, turns the helicopter back gently.
- **Look.** Grey weekday afternoon, dry, rain on a switch, an hour slider. Clean illustrated realism: flat believable colours, generated windows, proper road markings, no downloaded textures. Our own parked vehicles line the kerbs.
- **Car.** Ex-police pursuit saloon from the auctions: rear-drive, about 1,700 kg, switchable to front-drive in the debug panel.
- **Motorbike.** Supermoto, about 150 kg, leaning to about 50° dry and 38° wet. You come off only when you've earned it: about 30 km/h into something solid, sliding out past the limit, or looping a wheelie. One button puts you back on.
- **Helicopter.** Compact twin with a shrouded tail: about 2.5 tonnes, 10 m rotor. Lands on streets and on six to eight marked flat roofs, Centre Point being the hard one.
- **Damage.** Builds up over a run: alignment drifts until the car pulls to one side, brakes fade, the helicopter gets twitchier after rotor strikes and hard landings. Nothing stops dead, one button repairs, bodywork doesn't crumple.
- **The Run.** Oxford Circus to Cambridge Circus, any route, any vehicle, against the clock and the ghost of your best run.
- **Screen and controls.** Low chase camera, street-atlas corner map, street-name plates, helicopter strip. Controls as specified: DualSense first, Xbox prompts too, keyboard and mouse, all rebindable.
- **Sound.** Engine, tyres, rotor and horn generated in code, since with no speedometer the engine note is how you judge speed. No music.
- **Build.** Godot 4.8, typed GDScript, Jolt, our own vehicle physics on RigidBody3D. One handling file per vehicle, a live debug panel that saves, measured tests on all three after every change. Order: map, car, bike, skyline then helicopter, The Run, light traffic, with a stop for your verdict after each vehicle.

## Waits for later

On-foot play, combat and story. Police, cameras and the heat system. Pedestrians. The river core, bridges and boats. Interiors, voice and music. Crumpling damage. The lead's name and why they were grounded. A signed Mac build. The real title.

## How we'll know it worked

- You drive and ride from Oxford Circus to Cambridge Circus without falling through the map or snagging on it, and the top-down view matches the OpenStreetMap layout.
- The helicopter takes off from a street, hovers hands-off for ten seconds and lands on a marked roof.
- Everything works on the DualSense and on keyboard and mouse.
- It runs from the Mac app (tested first), the Windows .exe and the Linux build, as well as the editor.
- It holds 60 fps at 1080p on the Apple Silicon MacBook Pro and the RTX 4070 laptop, on the ground and in the air, with 30 fps as the accepted floor. A built-in benchmark measures this on your machines, because the build box has no graphics card.
- The handling numbers hold after every change. Starting targets, dry / wet: car 0 to 60 mph in about 6.5 s, stopping from 60 in about 37 m / 52 m, cornering at about 0.9 g / 0.65 g; bike 0 to 60 in about 4.5 s; helicopter drifting under 1 m in a ten-second hands-off hover in still air.
- Each vehicle passes only when you say it feels right. The slice passes if you still want another Run after twenty minutes.

## Flags

- True-scale real London was also The Getaway's hook in 2002. Ours differs by surveyed heights, today's city and being flyable, but the map alone won't set the full game apart.
- The corner map and the heat system are common ideas shown our own way: no radar with bars, no row of stars.
- Grey afternoon light is the least flattering for plain buildings, so windows, markings and parked vehicles carry the look.
- If the LiDAR service refuses, heights fall back to floor count × 3.5 m until tile TQ28SE arrives.
- The Mac build is unsigned, so macOS asks you to allow it the first time.
