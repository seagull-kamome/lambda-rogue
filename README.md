# lambda-rogue

**English** | [日本語](README.ja.md)

A terminal roguelike that reimplements the gameplay of Rogue 5.4.4 in
Idris 2 with the rc2 backend. The game's truth lives in
a pure Core; presentation, input and effects are modernised with
[termui](https://github.com/seagull-kamome/Idris2-rc2/tree/master/libs/termui).

- The classic 26 levels, the Amulet of Yendor and the climb back, and permadeath.
- Monster, item and probability tables based on Rogue 5.4.4's data.
- Deterministic RNG and replays. The same seed and command sequence produce
  the same result.
- An 80x24 classic layout and a 120x40 (or larger) wide layout.
- Mouse support, a command palette, themes, help, scores, and save/autosave.
- English and Japanese message catalogues, switchable with `--lang`,
  `settings.json`, or the `Ctrl-P` palette. Columns stay aligned by terminal
  cell width even when Japanese double-width glyphs are present. In Japanese,
  monster and item names are shown in Japanese too.
- Scores record the cause of death and show it on the score screen.
- Automatic fallback to ANSI themes on terminals without TrueColor, and to a
  monochrome theme when `NO_COLOR` is set.
- Animation speed settings and automatic disabling through `NO_MOTION` or
  `--no-animation`.
- Every feature is reachable from the keyboard alone.

> This project does not copy Rogue 5.4.4's C source code. The game logic is
> reimplemented independently in Idris 2; the original source is consulted to
> confirm behaviour and data tables. See
> [`doc/rogue-reference.md`](doc/rogue-reference.md) for details.

![Gameplay](doc/demo.gif)

A short run on seed `00000000000001fa`: kill the adjacent snake, step over to
a golden wand, pick it up, then open the inventory and help screens.

## Requirements

- Idris 2 0.8.x with the rc2 backend (`idris2-rc2`)
- `rc2base` 0.1.0 and `termui` 0.1.0 installed for Idris 2
- A C compiler (gcc or clang)
- `script(1)` if you want to run the PTY smoke test

If `idris2-rc2` is not on `PATH`, point at it explicitly:

```sh
export IDRIS2="$HOME/.idris2/bin/idris2-rc2"
```

## Build and run

```sh
# Build the application
idris2-rc2 --codegen rc2 --build lambda-rogue.ipkg
./build/exec/lambda-rogue
```

## Verification

```sh
./verify.sh
```

This runs a clean build, the full test suite (1589 checks), and a PTY smoke test
that starts, draws and quits the executable. Test data is isolated under
`build/verify-data`; real saves, scores and settings are not touched.

## Startup options

```sh
./build/exec/lambda-rogue --seed 0123456789abcdef --lang ja --theme amber
```

- `--seed <16 lowercase hex digits>`: start a new run with the given seed.
  Any existing `save.json` / `autosave.json` is deleted.
- `--lang en|ja`: display language for this launch. It overrides
  `language` in `settings.json`; otherwise the saved value, or English when
  there is none, is used. While running, the `Ctrl-P` entry
  `Switch language` / `言語を切り替え` toggles the language and saves the
  choice to `settings.json`.
- `--theme <id>`: theme for this launch. It overrides `theme` in
  `settings.json`. The ids are `classic-cga`, `modern-dark`, `amber`,
  `green-phosphor`, `high-contrast`, `colorblind-safe`, and `monochrome`.
- `--no-color`: disable colour and start with the monochrome theme. The
  `NO_COLOR` environment variable does the same.
- `--no-animation`: disable animations. The `NO_MOTION` environment variable
  does the same. This disables them for this launch even when settings enable
  them.
- With no seed, a new one is generated from the launch time (UTC nanoseconds)
  and the PID. If a previous save exists, that run resumes instead.
- The seed is shown and copied on the share screen (`Ctrl-S`).
- Language, theme and animation are presentation-only: they never change game
  state, the RNG, replays or `gameDigest`.

Example `settings.json`:

```json
{
  "schema": "lambda-rogue.settings.v1",
  "theme": "classic-cga",
  "animation": true,
  "animationSpeed": "normal",
  "language": "ja",
  "keys": {}
}
```

## Main keys

| Key | Action |
| --- | --- |
| `h` `j` `k` `l` / arrows | Move west, south, north, east (attack a monster) |
| `y` `u` `b` `n` | Move diagonally |
| `.` / `5` | Wait one turn |
| `H` `J` `K` `L` `Y` `U` `B` `N` | Run in that direction until something needs attention |
| digits, then a command | Repeat it: `20s` searches 20 times, `9.` rests 9 turns |
| `s` | Search the surroundings for traps and secret doors |
| `,` | Pick up an item underfoot |
| `>` / `<` | Descend / ascend stairs |
| `i` | Inventory |
| `q` / `r` / `e` | Quaff a potion / read a scroll / eat food |
| `w` / `W` | Wield a weapon / wear armour |
| `P` / `R` / `T` | Put on / take off a ring |
| `d` / `t` / `z` | Drop / throw / zap |
| `?` / `F1` | Help |
| `Ctrl-P` | Command palette |
| `F2` / `F3` / `F4` | Log filter / theme / animation |
| `F5` | Replay browser |
| `S` / `Ctrl-S` | Scores / share seed |
| `Q` / `Ctrl-C` | Quit |

- Moving into a monster attacks it.
- In the inventory, select a row and press Enter; clicks and double-clicks also
  work.
- Open the replay browser with `F5` or the palette, choose a file with the
  arrow keys, and press Enter to play it.
- During playback, Space pauses, `.`/Enter steps one command, `+`/`-` changes
  speed, `Left`/`Right` seeks by 10 commands, `Home`/`End` jumps to the start
  or end, `R` restarts, and Esc/q closes.
- Key bindings can be changed in `settings.json`; a settings screen is not yet
  implemented.
- Esc does not quit during normal play. Use `Q` or `Ctrl-C`.

## Saves and data

Data lives in `$XDG_DATA_HOME/lambda-rogue`, or
`$HOME/.local/share/lambda-rogue` when that is unset.

| File | Contents |
| --- | --- |
| `save.json` | Manual save written by the palette's "Save and quit" |
| `autosave.json` | Autosave every 10 forward turns |
| `scores.jsonl` | Completed runs, including the cause of death |
| `replays/*.json` | Replays of completed runs (seed + commands) |
| `settings.json` | Theme, animation, language, key bindings |
| `session.lock` | Session lock that prevents a second instance |

- On startup, `save.json` is resumed first, then `autosave.json`; the file
  that was read is deleted.
- On death or victory, the save is deleted and the score and replay are
  written.
- Loading a save cannot be used to avoid death.

## Accessibility

- The `monochrome` theme uses no colour and distinguishes information with
  bold, underline and inverse attributes only.
- `NO_COLOR` / `--no-color` disables colour completely.
- `NO_MOTION` / `--no-animation` disables animations.
- The high-contrast and colourblind-safe themes also use non-colour cues
  (underlines and symbols).
- Game glyphs are ASCII only, and every feature is reachable by keyboard.

## Fidelity and known differences

Differences from Rogue 5.4.4 are collected in chapter 17 of
[`doc/rogue-reference.md`](doc/rogue-reference.md). The main ones are:

- Monsters appear with equal probability within a depth band rather than by
  the original lookup; monster groups are not generated.
- Every level has all 9 rooms, with no reduced-room or maze levels. Room,
  monster, item and gold densities are provisional.
- Unidentified appearance lists may not match the original's exact lists, and
  a Xeroc's disguise is chosen deterministically from its monster ID.
- Secret doors use the original per-door probability and are rolled in
  corridor-dig order (`doorOrder`). Because the room layout itself is
  simplified, which doors become secret can still differ from the original.
- Identify scrolls choose one unidentified item kind from the pack instead of
  offering the original target-selection UI. Running (Shift and a direction)
  and counts (`20s`) are implemented; the original Ctrl-direction run and the
  `f` fight prefix are not.
- Water and lava terrain is not modelled. Levitation blocks traps, item
  pickup and stairs as documented.
- Lightning, fire and cold wands have no secondary effects beyond damage and
  saves (fire breath reflection is implemented). Thrown potions deal only
  `1d2` general damage without their kind-specific effects.
- Two-handed restrictions and weapon speed differences are absent. Missile
  stacks join by kind and bonuses rather than the original group number, and
  thrown items fly at most 6 cells. Weapon dice, values and weights match the
  reference table. The run starts with the original kit, and a wielded short
  bow shoots arrows thrown with `t`.
- Detection effects show temporary one-action map marks, polymorph prints a
  change message, and scoring follows the documented formulas (top 10 entries,
  integer gold loss on death, and winner sale values).

M5 slice 1 aligned search, the searching ring, the healing / extra healing
dice and maximum-HP increase, and magic missile's 1d4 with 5.4.4. M5 slice 2
moved the game log, help, palette, status, prompts, scores and error messages
onto the English/Japanese catalogue; messages from old saves fall back to
their stored English text. It also added the palette language switch,
cell-width-aligned columns for double-width text, and the score cause column.
M5 slice 3 added theme auto-fallback and `--theme`, animation speed and reduced
motion, the replay browser with seeking, and accessibility improvements.
M5 slice 4 added secret doors: a fraction of closed doors now look like walls
until `Search` reveals them as closed doors, and the searching ring can find
them during its free search. M5 slice 5 gave Orcs their greedy behaviour:
they prefer visible gold, pick it up, and drop it when killed. M5 slice 6
limited the wand of light to the current room instead of the whole level.
M5 slice 7 made Xerocs mimic floor items until they move, attack, or are hit.
M5 slice 8 replaced turn-number regeneration with quiet turns since the last
HP loss, so resting heals on the original's schedule. M5 slice 9 limited the
scroll of remove curse to the worn armor. M5 slice 10 made levitation skip
hidden traps instead of triggering them. M5 slice 11 made aggravate wake
sleeping monsters before they chase. M5 slice 12 made the scroll of sleep put
its reader to sleep instead of every monster. M5 slice 13 made starvation
cause fainting and a `-850` nutrition death instead of draining HP. M5 slice
14 made levitation block picking up items and using stairs. M5 slice 15
limited the scroll of hold monster to monsters within two paces and made
attacking a held monster break the hold. M5 slice 16 added slime mold as the
one-in-ten fruit in the food slot. M5 slice 17 made healing potions cure
blindness, confusion and hallucination, and see invisible cure blindness.
Later M5 slices, through slice 123, are recorded in `doc/design.md`; slice 99
separated weapon hit and damage bonuses into distinct fields, slice 101 showed
cancelled invisible monsters in the sidebar, slice 102 kept off-screen floor
items out of it, slice 103 limited its monster line to visible or detected
monsters, slice 104 counted only explored rooms and revealed traps in the
sidebar, slice 105 kept revealed traps on the remembered map, slice 106
suppressed animation effects for unseen or concealed monsters, slice 107 made
hover describe detected monsters and items on remembered cells, slice 108
kept unseen monsters' door openings out of the message log, slice 109 made
the sidebar item line show only visible or detected floor items, slice 110
made hover name magic items carried by monsters while magic detection is
active, slice 111 suppressed dragon fire breath when the player cannot see
the dragon, slice 112 rejected out-of-range numeric fields in saved
scores, slice 113 kept concealed sleeping monsters from consuming the
wake roll, slice 114 rejected saved rooms with invalid geometry, size or
overlapping bounds, slice 115 aligned the magic-detection documentation with
the separate weapon hit and damage bonuses, slice 116 rejected duplicate item
IDs in the saved found-item history, slice 117 rejected saved messages with
negative turn numbers, slice 118 rejected message turns in the future and
quiet-turn counts beyond the current turn, slice 119 stopped the wand of
polymorph from announcing the new monster, matching the original, and slice 120
rejected saves with overlapping monsters or traps on the same level, and
slice 121 rejected saves whose current level was not first in the level list,
and slice 122 rejected inconsistent pack inventories and invalid charge or
enchantment values on items, and slice 123 rejected saves whose player HP
disagreed with the recorded outcome, slice 124 rejected saves with gaps
in the visited level ladder, and slice 125 rejected won saves without the
amulet in the pack, and slice 126 rejected saves whose experience disagreed
with the player level, and slice 127 rejected saves whose outcome disagreed
with hunger or victory depth, and slice 128 rejected saves whose stairs were
missing or mismatched their tiles, and slice 129 rejected saves whose death
cause named no monster or trap on the current level, and slice 130 made the
fuzz invariants require that reachable states pass save validation and that a
played game round-trips with the same digest, slice 131 rejected saves
whose message log was not in newest-first turn order, slice 132 rejected
saves whose player stood on impassable terrain, slice 133 rejected saves
with monsters on impassable terrain, slice 134 rejected saves with a
monster sharing the player's cell, slice 135 rejected saves with floor
items on impassable terrain, slice 136 rejected saves with traps on
impassable terrain, slice 137 rejected saves whose visible cells were not
explored, and slice 138 rejected saves whose player cell was not explored,
and slice 139 rejected monsters whose maximum HP was outside their kind's
hit-dice range, slice 140 rejected wands above their kind's maximum charges,
slice 141 rejected statuses that the player or monsters cannot receive, and
slice 142 rejected cursed or protected flags on item kinds that cannot carry
them, slice 143 rejected ring enchantments outside their generated values, and
slice 144 rejected statuses with impossible remaining durations, and slice 145
rejected item counts outside their kind's generated range, and slice 146
rejected saves holding more than one Amulet, slice 147 rejected saves with gold
in the pack, slice 148 rejected weapons enchanted below -3, and slice 149
rejected known item kinds that are never identified, and slice 150 rejected
rings whose curse flag cannot match their enchantment, and slice 151 rejected
cursed weapons and armor whose enchantment does not match a curse, and slice
152 rejected player statuses lasting longer than their source allows, and slice
153 rejected levels whose up staircase was never explored, slice 154 rejected
visited lower levels whose down staircase was left unexplored, and slice 155
rejected packed items that were never marked as found, and slice 156 rejected
flytrap holds with no venus flytrap on the current level, and slice 157 rejected
foodless-level counters larger than the current depth, slice 158 rejected
held monsters that were not chasing and mimics marked cancelled, slice 159
rejected revealed traps on unexplored cells, slice 160 rejected wins off the
up staircase and deaths by hidden or distant traps, slice 161 rejected
deaths by monsters that could not reach the player, and slice 162 rejected
trap deaths below depth 26 and deaths by traps that cannot deal damage, and
slice 163 rejected unreachable or unknown death causes, slice 164 rejected
traps on open doors or stairs, and slice 165 rejected stairs outside rooms.

## Next priorities

1. **Remaining fidelity**: room counts and mazes, monster groups, ranged bow
   attacks, two-handed and weapon-speed rules, run/rest, identify target
   selection, wand secondary effects and thrown potions from chapter 17 of
   `doc/rogue-reference.md`.
2. **Release work**: fuzzing, performance and packaging.

## Documentation

| File | Contents |
| --- | --- |
| [`doc/design.md`](doc/design.md) | Overall design, M1–M5 roadmap, decision log |
| [`doc/core-api.md`](doc/core-api.md) | Core types, the `step` contract, invariants and notes |
| [`doc/rogue-reference.md`](doc/rogue-reference.md) | Rogue 5.4.4 data tables and known differences |
| [`doc/persistence.md`](doc/persistence.md) | Save, replay, score and settings schemas |
| [`doc/m1-measurements.md`](doc/m1-measurements.md) | Rendering, `step` and generation measurements |

## License

lambda-rogue itself is released under the **BSD 3-Clause License**. See
[`LICENSE`](LICENSE) for the full text.

Rogue 5.4.4 is distributed under a BSD 3-clause-style licence
(Copyright (C) 1980-1983, 1985, 1999 Michael Toy, Ken Arnold, Glenn Wichman).
Redistribution terms for material derived from the original, such as monster
and item names and classic messages, follow the original licence reproduced in
chapter 18 of `doc/rogue-reference.md`.
