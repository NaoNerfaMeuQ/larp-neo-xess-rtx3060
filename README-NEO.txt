LarpCity Neo - Test 5 (Windows NVIDIA) - EXPERIMENTAL C++ edition
==================================================================

THIS IS NOT THE REGULAR LARPCITY BUILD.

  Regular LarpCity (v1.2.x)   https://github.com/larpcity/larp/releases
                              The builds most people should use. The "Latest"
                              release is there and stays there.
  LarpCity Neo (this zip)     https://github.com/larpcity/larpcity-neo
                              An experimental rewrite of the program in C++.
                              For testers.

How to tell them apart
----------------------
             LarpCity Neo                    Regular LarpCity
  folder     LarpNeo\                        Larp\
  window     title starts "LarpCity Neo",    title shows "LarpCity v1.2.x"
             build name "neo-t5"
  play.log   starts "larp build neo-t5"      has "larp build v1.2.x"
             and "LarpCity Neo is the C++
             edition, separate from the
             regular LarpCity 1.2.x builds"
  BUILD.txt  starts "LarpCity Neo"           starts "LarpCity v1.2.x"
  bin\larp.exe --version
             says "LarpCity Neo neo-t5"

What Neo is
-----------
LarpCity is being rewritten from Rust to C++. Neo is that rewrite as far as it
has come:

  C++ in Neo         the program itself: command line, loader, the console's
                     system services (kernel, files, memory, input, audio,
                     storage, saves ...), the hooks into the title, and the
                     reading of settings.ini and controls.ini.
  Still Rust in Neo  the whole GPU and shader layer (device, pipelines, shader
                     translation, presentation, DLSS/FSR, the F9 panel). It is
                     the released LarpCity source, commit 06c7b857 (the commit
                     v1.2.6-rc.2 is built from), linked into larp.exe.

So the picture should look like v1.2.6-rc.2, and everything around it is new
code with far less testing. Expect bugs the regular builds do not have.

Not in Neo yet (the regular builds have these)
  - the trainer (LARP_TRAINER)
  - languages other than English
  - native DualSense features (pads are read through XInput and SDL3)
  - a Linux package (the AMD build of Neo is a separate zip)

This package contains NO game files. You need your own copy of the game.

Install (always a NEW folder)
-----------------------------
1. Extract the zip anywhere that is NOT your Larp folder and NOT the game's
   folder. You get a "LarpNeo" folder. Never extract it over a Larp folder.
   There is no UPDATE zip for Neo, and never extract a new test over an
   older LarpNeo folder: the launchers stop with "bin\ is from another test".
2. EITHER run  copy-from-larp.cmd  and name your regular Larp folder. It
   COPIES your game folder setting, saves and settings (not the shader cache) into
   LarpNeo. Your Larp folder is only read, never changed.
   OR run  configure.cmd  and pick your game folder for a clean start.
3. Run  series-x.cmd  (Xbox Series X) or  series-s.cmd  (Series S, recommended
   for 6-12 GB VRAM cards).
   OR double-click  LarpNeo.exe : a window that does the same (Play, the
   console, the input), shows what the system check recommends for this PC
   (This PC), edits options.ini (Settings) and runs copy-from-larp and
   configure (Tools). It starts larp.exe exactly as series-x.cmd and
   series-s.cmd do; those keep working without it.

Neo keeps everything in its own folder: LarpNeo\cache, LarpNeo\data,
LarpNeo\logs. It does not read or write your Larp folder. (Started by hand,
without the launchers, larp.exe uses %LOCALAPPDATA%\larp-neo, not the regular
build's %LOCALAPPDATA%\larp.)

Shader cache
------------
Neo's cache is LarpNeo\cache, its own. THIS TEST REBUILDS IT: the first start
rebuilds the shader cache, and a copied v1.2.x cache is not reused (nor is
the cache of Neo Test 1 or 2). The build carries fixes to the shader
translation that were merged in larp after v1.2.6-rc.2, and they change
what every translated shader is filed under. The rebuild happens once and
is SLOW (it can take 30-60 minutes on the landing screen with a progress
bar at the top). Let it finish; the next start is fast again.
copy-from-larp.cmd does not copy the shader cache in this test (it could
not be reused); it copies your game folder setting, saves and settings.
Do not point Neo at the Larp folder's cache itself: Neo's other cache folders
(images, storage) have their own format.

Going back
----------
Delete the LarpNeo folder. That is all: nothing was installed anywhere else and
your Larp folder was never touched. Keep using the regular build from Larp\.
If you want to keep saves made in Neo, copy LarpNeo\data\7952987A\saves first.

Low-end mode (older and weaker graphics cards)
----------------------------------------------
Optional, and off unless you turn it on: with graphics_mode = default (the
shipped value) the program runs exactly as without it.

Recommended by card:
  4 GB                          graphics_mode = lowest
  6 to 8 GB                     graphics_mode = low
  10 GB and more                default
Set it in LarpNeo\options.ini. Start with series-s.cmd on these cards.

What a mode is: a bundle of defaults.
  low     1920x1080 output; a frame-rate cap of 30 (an even 30 feels better
          than an uneven 40); the card's memory is reserved for the game, no
          texture is kept for later while the card is full, and on cards
          under 7 GB the residency priorities are off;
          pipelines are compiled by the program's own count of threads
  lowest  as low, with 1280x720 output, texture detail one level down, no
          ray-traced shadows of moving objects, the smallest ray-tracing
          structures
UNTESTED IN GAME: the two ray-tracing values of lowest (rt_dynamic_shadows =
off, bvh_quality = low) have never been run in the game with this program.
If the picture looks wrong in lowest, give them your own values in
settings.ini (any value there wins over the mode) or use low, and tell us.
A mode never overrides you. Whatever you set in the F10 menu or in
data\7952987A\settings.ini wins, nothing is written to that file, and
play.log has one line, "graphics mode ...", listing what the mode set and
what it left because you had set it. One exception to know: with a mode on,
frame_rate = 60 and preload_threads = high in options.ini count as "not
chosen" (they are the values the file ships with), so the mode's own apply;
any other value there stands, and for 60 in a mode you set the cap in the
menu.
A mode does not make an unsupported card work: cards without hardware ray
tracing (GTX 10 and 16 series, RX 5000 and older) still draw a wrong picture.
Not run in game by us on a weak card yet: please report what you see, with
play.log.

System check
------------
At each start the program looks at this PC (card and its memory, driver,
processor, memory, page file, the drive of the game, display, Windows) and
says what it recommends for it. It takes a few milliseconds, uses no network
and never changes a setting.
- play.log has a block "System check": what was found, what this run uses,
  and "recommended for this PC" with a reason for each line.
- LarpNeo\recommended-settings.txt is written anew at each start, with lines
  ready to copy into options.ini and settings.ini, and things to do outside
  the program (move the game to an SSD, let the page file grow, plug the
  laptop in). "you have X" marks where your own value differs: it is only
  compared, never changed.
- Lines that begin [advisor] in the window and at the end of play.log are
  the short form. On a card with 8 GB or less that runs graphics_mode =
  default, one of them recommends the mode. To silence them, start with the
  environment variable LARP_NO_ADVISOR=1 (or the line LARP_NO_ADVISOR=1 in a
  file bin\neo-switches.txt).
"Unknown" in the block means Windows did not answer that question; nothing is
recommended from a value that is unknown.

Known issues in Test 5
----------------------
- Not performance-gated. In one 3-minute test run Neo stuttered more than
  v1.2.6-rc.2: 10th-percentile fps 13.6 against 18.8 (median 20.6 against
  20.7, same machine, not the same route).
- The DirectStorage result store starts empty in Neo (its own format), so
  the first sessions decode the game's data again, with possible short
  hitches.
- Mouse look is not confirmed. Keyboard and mouse drove the player in tests;
  the camera on the mouse has not been re-checked on this build.
- Button prompts: with no controller connected (or LARP_CONTROLS=mnk) the
  prompts show keyboard key caps. PlayStation symbols are not drawn: with a
  PlayStation pad the title's own pictures stay.
- PlayStation pads (DualSense, DualShock 4) are read through SDL3: SDL3.dll
  is in LarpNeo\bin now (it was missing in Test 1). No trigger rumble,
  adaptive triggers or light bar yet: the regular build's own DualSense
  path is not ported.
- keyboard_driving, flight_* and ads_sensitivity in controls.ini are read
  but not applied yet.
- The F10 settings menu is the classic panel: the Controls tab does not
  write its changes, no settings export or import, English only.
- Not run in game by us yet: 5120x1440, and the F10 menu's picture. Please
  report what you see.
- This zip is the NVIDIA build. The AMD build is a separate zip and has
  never run on an AMD card.
- Microsoft Defender may flag a new unsigned larp.exe with a machine-learning
  detection (...!ml). Compare the SHA-256 in BUILD.txt with the release page.
- This exact build was started only from the command line before release
  (version, paths, unit tests). The in-game tests were made
  on the builds just before it.

Mods
----
larp.exe loads .dll and .asi mods natively at startup - no xinput1_4.dll
proxy needed:

1. Create a "mods" folder inside your LarpNeo folder (LarpNeo\mods).
2. Drop your mod's .dll or .asi into LarpNeo\mods.
   - Plugin hosts: a mods folder with an .asi plugin host DLL in it (one the
     regular build knows) is that host's plugin folder. The host loads every
     .asi beside it itself, so once it has loaded, larp leaves those .asi
     files to it instead of loading them a second time. If the host fails to
     load, larp loads them itself, as without it. To have a standalone .asi
     loaded by larp alone, put it in another mods folder, such as
     LarpNeo\bin\mods.
3. To start with all mods disabled, put the line  LARP_NO_MODS=1  into
   LarpNeo\bin\neo-switches.txt (create the file; the launchers clear the
   LARP_ variables of your shell, this file is read instead).

The folders are read in this order: LarpNeo\mods, LarpNeo\bin\mods,
%LOCALAPPDATA%\larp-neo\mods. A file name found in an earlier folder is not
loaded again from a later one. play.log says "mod loaded" or "mod failed to
load" (with the Windows error) for each file. Mods in your regular Larp\mods
folder are NOT read: copy them into LarpNeo\mods.
A winmm.dll proxy beside larp.exe is loaded as well. For mods that only start
in a host program they know, the line  LARP_HOST_NAME=<file name>  in
neo-switches.txt shows larp.exe under that file name while the mods load.
New in this test and not run in game by us with any mod yet: please report
what you see, with play.log.

Controls
--------
- F9  performance panel
- Keyboard + mouse: custom keys by copying controls.example.ini to
  controls.ini in the LarpNeo folder.
- The launchers skip the intro video. To watch it, run  series-x.cmd -Intro
  from a command prompt in the LarpNeo folder.

Reporting a problem
-------------------
Neo problems go to   https://github.com/larpcity/larpcity-neo/issues
NOT to the larp repository: the people there support the regular builds.
Say it is LarpCity Neo Test 5 (neo-t5), your card, driver and CPU, and attach
LarpNeo\logs\play.log, or the zip that  LarpNeo\bin\larp.exe zip-logs  makes
(play.log and the crash files together). After a
crash the window shows a line "larp crashed: ..." that names a file
LarpNeo\logs\crash-<date>-<time>.txt: attach that file too.

Source and licence
------------------
GPL-3.0-or-later (LICENSE.txt). Source of this build:
  https://github.com/larpcity/larpcity-neo  (tag neo-t5), which names
  https://github.com/larpcity/larp  at commit 06c7b857 as the Rust code it
  links in.
