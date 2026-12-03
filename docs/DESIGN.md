# Sightglass design specification

This document is the source of truth for how Sightglass looks and behaves. It is written for whoever implements a screen, human or AI agent. Scope and requirements live in `docs/PRD.md`; this file covers design only. Where the two disagree, raise it rather than guess.

## 1. Principles

1. **Menu bar first.** Every module is fully usable from its own menu bar item and panel. The main window is a larger view of the same things, never a requirement.
2. **Three value states, everywhere.** A value is measured, estimated, or unavailable. Unavailable is a dash, never a zero.
3. **Colour means something.** The interface is neutral. Each resource has one hue, used in graphs only. Amber and red are reserved for attention and always come with a shape or a word.
4. **Numbers sit still.** Tabular digits, fixed widths, no layout shift when a value changes.
5. **Evidence is one step away.** Every total opens what it is made of. Every finding opens the stretch of history that supports it.
6. **Native.** System font, system materials, standard window behaviour, SF Symbols. Nothing should look like a web page in a window.
7. **Honest motion.** Graphs advance one real sample at a time. They never tween between samples.

## 2. Surfaces

| Surface | What it is |
|---|---|
| Menu bar item | One per enabled module, plus a combined item. Fixed width. |
| Panel | Opens under an item. Glass, 400 pt wide. One per module, plus the combined overview panel. |
| Pinned panel | A panel kept open as a small floating window (always on top, movable). Same content. |
| Main window | Sidebar plus content. Larger versions of the panels, with history and tables. |
| Notification | System notification from an alert rule or a high-severity finding. |
| Command line | `sightglass` reads the same data as text or JSON. |

## 3. Tokens

Implement these once as a Swift token file. Do not hard-code values in views.

### 3.1 Colour

| Token | Dark | Light | Use |
|---|---|---|---|
| `window` | `#15161A` | `#F2F3F6` | Window background behind glass |
| `surface` | `#1B1D22` | `#FFFFFF` | Content area behind tables and charts |
| `card` | text colour at 4.5% | ink at 4% | Grouped content |
| `cardStrong` | text colour at 8.5% | ink at 7.5% | Selected segment, tracks, tiles |
| `line` | white 9% | ink 10% | Hairlines |
| `lineStrong` | white 17% | ink 17% | Control and glass edges |
| `text1` | white 95% | `#080C14` 92% | Values and titles |
| `text2` | white 70% | `#080C14` 68% | Supporting text |
| `text3` | white 54% | `#080C14` 58% | Labels (keep 4.5:1 or better) |
| `accent` | `#4C9BFF` | `#0A6CFF` | Selection, primary button, playhead |
| `accentText` | `#8CC0FF` | `#0A57CC` | Links and accent-coloured text |
| `ok` | `#62D9A6` | `#0C7548` | Healthy, running, granted |
| `warn` | `#FFB647` | `#955800` | Look when convenient |
| `critical` | `#FF7468` | `#C2281C` | Act now, errors, destructive actions |

Resource hues, graphs only:

| Resource | Dark | Light |
|---|---|---|
| CPU, performance cores | `#5AA9FF` | `#1B67D6` |
| GPU, models | `#B9A0FF` | `#6748D0` |
| Memory, efficiency cores | `#4FD1C5` | `#0B837B` |
| Disk | `#F2C14E` | `#8F6400` |
| Network | `#7FD992` | `#197C36` |
| Power | `#FF9F5A` | `#B54F0C` |
| Heat | `#FF8076` | `#C23428` |

Rules:

- Stacked parts of one resource use the same hue at 60%, 34% and 16% opacity.
- A tinted attention background is the semantic colour at 10 to 12% with a 1 pt inner edge at about 32%.
- Prefer the system's semantic colours where one matches, so Increase Contrast works.

### 3.2 Type

System font throughout. All digits tabular (`monospacedDigit`).

| Style | Size / weight | Use |
|---|---|---|
| Primary value | 30 / semibold (38 to 40 in a panel hero) | The main figure of a card or panel |
| Secondary value | 20 / semibold | Supporting figures |
| Area title | 26 / bold | Sheet and page titles |
| Section title | 17 / semibold | Window toolbar title |
| Row title | 13 / semibold | List rows, card titles |
| Body | 13 / regular, line height 1.38 | Text and table cells |
| Small | 11.5 / regular | Supporting text |
| Label | 11 / semibold, uppercase, +4.5% tracking, `text3` | Section labels |
| Mono | 12 monospaced | Paths, ports, process names, logs |

A unit is set at 58% of its value's size, semibold, in `text2`, directly after the value.

### 3.3 Space, shape, size

- Spacing scale: 4, 8, 12, 16, 22, 32.
- Corner radii: 6, 9, 14, 20, 26. Nested corners are concentric: inner radius = outer radius − gap.
- Control heights: 22 in the menu bar, 24 in rows, 28 standard, 36 primary. Buttons are capsules.
- Panel: 400 pt wide, radius 24, padding 14, 12 between sections.
- Window sidebar: 228 pt. Toolbar: 52 pt. Content padding: 22.

### 3.4 Motion

| What | Timing |
|---|---|
| Value change | 180 ms cross-fade or numeric content transition; digits never slide sideways |
| Bars and gauges | 900 ms, ease-out (`0.3, 0.7, 0.3, 1`) |
| Hover lift | 200 ms, 2 pt |
| Panel open | 220 ms, scale 0.96 to 1 from the item |
| Playhead | 250 ms |
| Live pulse (recording, running) | 1.8 s loop |

Reduce Motion removes every loop and transition.

## 4. Materials

- **Glass** (the system's Liquid Glass material): panels, pinned panels, the sidebar, the toolbar, menus.
- **Card**: a group inside a glass surface or on the solid surface.
- **Solid surface**: tables, charts, anything with many numbers. Opaque, so contrast is fixed.
- Never stack glass on glass. Never put dense figures directly on glass.
- Reduce Transparency replaces glass with the solid surface and the same edge.

## 5. Icons

Use SF Symbols. Suggested symbols (check that each exists in the current SF Symbols set and pick the nearest if not):

| Meaning | Symbol |
|---|---|
| CPU | `cpu` |
| GPU | `cpu.fill` or a display-card symbol |
| Memory | `memorychip` |
| Disk | `internaldrive` |
| Network traffic | `arrow.up.arrow.down` |
| Power | `bolt` |
| Battery | `battery.75percent` (level-matched) |
| Temperature | `thermometer.medium` |
| Fan | `fan` |
| Overview | `gauge.with.needle` |
| Timeline | `timeline.selection` |
| Apps | `square.grid.2x2` |
| Insights | `lightbulb` |
| Developer | `chevron.left.forwardslash.chevron.right` |
| Container | `shippingbox` |
| Port | `powerplug` |
| Worktree | `arrow.triangle.branch` |
| Agent | `sparkles` |
| Model | `square.stack.3d.up` |
| Quota | `chart.pie` or a progress ring drawn in code |
| Provider status | `waveform.path.ecg` |
| Internet | `globe` |
| Wi-Fi | `wifi` |
| Privacy | `lock.shield` |
| Alerts | `bell` |
| Settings | `gearshape` |
| Pin a panel | `pin` |
| Open in window | `macwindow` |
| Attention | `exclamationmark.triangle` |
| Information | `info.circle` |
| Healthy | `checkmark.circle` |

**The Sightglass glyph** is drawn in code, not taken from a symbol: a circle (radius 8.5 in a 24 pt box, 1.6 pt stroke) with one wave across it just below centre, like the liquid line in a sight glass. Its states:

| State | Drawing |
|---|---|
| Calm | Ring and wave in the menu bar text colour. No colour, no motion. |
| Notice | A filled amber dot cuts into the ring at the top right, with a 1 pt gap. |
| Critical | The dot becomes a red triangle. Shape changes as well as colour. |
| Paused | Dashed ring with a pause mark. |

The glyph never moves continuously, in the menu bar or in a panel: a loop that runs for as long as something is open costs a redraw every frame and draws the eye from the figures. The one motion is a settle when its panel opens: the liquid starts 1.5 pt high and comes to rest in a single spring (about 0.7 s). Under Reduce Motion it does not move at all.

## 6. Menu bar items

- Height 22, corner 7, horizontal padding 7 to 8, 12 pt semibold tabular value, 10 pt medium label in `text3`.
- An open item takes the `cardStrong` background with a 1 pt inner edge.
- **Combined item (default):** glyph plus up to three values the user chooses. Fixed columns: glyph 16, then value columns sized for their worst case (for example `CPU 100%`, `GPU ≈100%`, `MEM 100%`, `SSD 99.9 TB`, `↓ ≈99.9 MB/s`), 6 pt gaps. Values are right-aligned in their columns. The label and the unit are always drawn; a column is never narrowed by dropping them. Measured on macOS 27.2 with the system font: CPU 61 pt, memory and temperature 63 pt, disk and battery 67 pt, GPU 69 pt (an estimated share, `≈100%`), power 70 pt, each rate 75 pt (an estimated rate with a decimal, `≈99.9`), network 85 pt; the default combined item (CPU, memory, download) is 249 pt. `StatusItemMetrics` computes these from the fonts; tests check every worst case.
- **Glyph only:** the glyph alone, for crowded menu bars.
- **Per-module items:** short label plus value, each fixed width: `CPU 23%`, `MEM 71%`, `NET ↓ 4.2`, `SSD 212 G`, `PWR 62°`, `DEV 3`, `AI 62%`. A module may show a 44 pt mini graph instead of, or beside, its value.
- **Styles:** every item and every cell of the combined item can be drawn in one of the styles of section 16.2.
- A value that needs attention takes `warn` or `critical`; nothing else in the item changes colour.
- Values never wrap and the item never changes width. Test every item with its widest possible value.
- Click opens the panel. Right-click offers Open window, Pause recording, Settings, Quit.
- If macOS hides an item behind the overflow control, its panel still opens from there at the same size.
- VoiceOver reads an item as one sentence, for example "CPU 23 percent, memory 71 percent, download 4.2 megabytes per second."

## 7. Panels

### 7.1 Common frame, in this order

1. **Header:** a 26 pt tile with the module symbol in the module hue, the title, one supporting line; on the right a pin button and an open-in-window button.
2. **Hero:** the main figure in the module hue, with two or three supporting figures.
3. **Live graph:** 64 pt high, radius 10, on a card background; line 1.6 pt in the module hue over an area fill at 18%.
4. **Breakdown:** the parts of the figure (cores, memory composition, volumes, temperatures).
5. **Key facts:** a card of label and value rows, 12 pt, label in `text2`.
6. **Who is using it:** up to five owner rows.
7. **Action or finding,** when there is one.
8. **Footer:** the range control (Live, 1 h, 6 h, 24 h, 7 d) on the left, a link to Timeline or the area on the right.

Every row is a link to its detail.

### 7.1.1 History and time travel, in every panel

A panel is not only "now". The user can go back on any graph and see who was using the resource then.

**Ranges.** The range control offers Live, 1 h, 6 h, 24 h and 7 d. It applies to the graph, the owner list and the key figures together.

| Range | Window | One step on the graph | Owner detail |
|---|---|---|---|
| Live | last 2 minutes | 1 s | live sample |
| 1 h | last hour | 10 s | 5 s samples, bucketed to 10 s |
| 6 h | last 6 hours | 1 min | 1 min |
| 24 h | last day | 5 min | 1 min, bucketed to 5 min |
| 7 d | last week | 30 min | 5 min, bucketed to 30 min |

**The hero graph is stacked by owner.** Outside Live, the graph is a stacked area: the top four owners in the range as layers, the rest as "other". The total is the top edge. Each layer keeps one tint for the whole range, taken from the module hue at stepped opacities, and the same tint marks that owner in the list below. In Live the graph may be a single line for calm.

**Buckets are honest.** When one step covers many samples, draw the average as the line and the minimum-to-maximum as a soft band behind it. Never draw only the average of a long bucket.

**Playhead.** Moving the pointer over the graph shows a vertical playhead with a time label. While it is on the graph:

- the hero figure shows the value at that time;
- the owner list re-ranks to that moment, and each row shows that owner's value then;
- a small "Now" button appears; clicking the graph pins the playhead, Esc or "Now" releases it.

Left and right arrows step one bucket. Scrolling sideways pans; pinching zooms between ranges.

**Selecting a stretch.** Dragging across the graph selects a window. The panel then answers "who used it in this stretch":

- one summary line: average, peak with its time, and the leading owner;
- each owner row shows its share of the total in the window, its average and its peak;
- for CPU also core-time (for example "14 core-minutes"), for network bytes, for energy watt-hours.

**Activity strips.** Under the hero graph, each top owner has a thin strip on the same time axis: one rounded cell per bucket, its opacity following that owner's use in that bucket. Five strips show at a glance who was active when, without reading a single number. Strips and playhead move together.

**Markers.** Small ticks on the time axis mark moments worth a look: a spike, an app launch, a thermal change, a finding. Hover names it; click moves the playhead there.

**Compare.** A faint dotted line shows the same range one period earlier (the previous hour for 1 h, yesterday for 24 h). It can be switched off.

**Gaps.** Where nothing was recorded (asleep, paused, not running), leave the graph empty with a hatched gap. Never join across a gap.

### 7.2 Overview (combined item)

Vitals as four small cards in a 2 × 2 grid (CPU, Memory, GPU, Network), each with label, value and sparkline. Then one line of secondary vitals (temperature, power, battery, free disk). Then "Using your Mac now" with the top three owners (CPU share bar, and `CPU · memory · power` on the right). Then the current finding, if any. Then three one-line rows: Developer, AI, Internet. Footer: Sightglass's own cost and the search shortcut.

### 7.3 CPU

Hero: total percent; user, system, idle. Graph: stacked by owner with playhead, selection and five activity strips (section 7.1.1); in Live, user and system as two layers. The key question this panel must answer in two gestures: "which process used the CPU in the last hour, and when?" Breakdown: one bar per core, performance cores in the CPU hue and efficiency cores in the memory hue, with cluster averages and frequencies above. Facts: load 1, 5, 15 min; processes and threads; temperature and thermal state; CPU power (a dash where the chip does not report it); uptime. Owners by CPU. A GPU card at the bottom: utilisation, memory in use, a 30 pt graph.

### 7.4 Memory

Hero: used of total; a pressure chip (normal, warning, critical). Breakdown: a composition bar (app, wired, compressed, cached, free) with a legend. Graph: last hour, used as a line with area, swap as a dashed line, pressure periods as tinted bands. Facts: swap used and rate; compression ratio; page-ins and page-outs. Owners by footprint, each with its change over the last hour. One suggestion card when something large is idle. Never offer a "clean memory" button.

### 7.5 Network

The panel answers three questions without leaving the menu bar: how fast is it now, who is using it, and where is it going.

Under the owners list, a segmented switch changes the list between **Apps** (each app's down and up rate, its total in the selected range, and a share bar) and **Sites** (each remote site by name, its rate and total, and the apps talking to it as small icons). A row opens to the other dimension: an app shows its sites, a site shows its apps. Ranges, playhead, selection and activity strips work as in section 7.1.1, so "what used the connection between 14:00 and 15:00" is two gestures. A **Usage** line gives totals for today, this week and this month, split by interface (Wi-Fi, Ethernet, hotspot). A **Speed** card keeps the last tests as a small history and shows the current link rate beside the measured speed.

Site names are shown only where the system reports them; an address without a name is shown as the address, never guessed. Site history stays on this Mac, is kept for 24 hours by default, and can be switched off, shortened, cleared, or excluded per app in Settings.

Hero: down and up rates. Graph: download above a centre line, upload below. A quality card: rating chip; latency, jitter, loss; a small latency line; last speed test and a Run test button. Facts: signal and noise; channel and link rate; router and DNS; public address (only when the user turned the lookup on); VPN (labelled a best guess). Owners by traffic. Footer: drops today.

### 7.6 Disk

One card per volume: name, free of total, a bar with used and purgeable (purgeable at 40% opacity). Activity graph: read and write. Owners by I/O. A finding when the disk is filling. A "developer space you can get back" card that links to Packages and toolchains.

### 7.7 Power and heat

A battery card: charge ring, time remaining, health and cycles, adapter. System power figure and graph; component power in one row with dashes where unavailable. Temperatures as label, bar, value rows; anything at or above 60 °C uses the power hue. Fan speed, read-only. Owners by energy.

### 7.8 Developer

Header adds a search button. Sections, each compact: **Agents** (tool, worktree, state, CPU and memory; "waiting for you" in `warn`), **Worktrees** (state dot, name, short status, CPU and memory; a Remove button only when merged and idle), **Containers** (state dot, name, memory against limit, CPU, a restart button), **Listening ports** as chips (a port reachable from the local network in `warn`), and a reclaim row linking to Packages and toolchains.

### 7.9 AI

**Coding-tool usage:** one card per tool with a ring, the countdown to reset as the main figure, a week bar, and a source chip ("local files" or "estimate"). **Local models:** state dot, model, server, memory held, Unload or Test speed. **Provider status:** one row per provider; an incident row is tinted and links to details. **Agents running now.**

## 8. Main window

### 8.1 Shell

- Sidebar (glass): window controls, a search field with ⌘K, then Overview, Timeline, Apps, Insights; a "Work" group with Developer, AI, Network; at the bottom Alerts, Settings, and a small card showing recording state and Sightglass's own cost.
- Toolbar: back button on detail views, the title (with a breadcrumb on detail views), a range control, context chips.
- Content on the solid surface. Two-column sections wrap to one column when narrow; wide tables scroll inside their card.

### 8.2 Areas

| Area | Content |
|---|---|
| Overview | Six vital cards; "Using your Mac now" table with an owner or worktree switch and a coverage line; per-core bars; findings; summary cards for Developer, AI, Internet. |
| Timeline | A playhead over stacked lanes (CPU by top owners, memory with swap, energy, network, temperature); finding markers on the time axis; below it, what was using the Mac at the playhead, the finding, and events in range. Click moves the playhead. |
| Apps | Owner table (CPU, memory, energy, disk, network, GPU as an estimate) with a totals row; an inspector for the selected owner with four small graphs, its processes, what else it belongs to, and actions. |
| Insights | Finding cards (title, rule chip, plain explanation, when, evidence, actions, a small evidence graph) and the list of rules with switches. |
| Developer | Worktrees table; agent session cards; containers table with runtime host cost; listening ports table. |
| Packages and toolchains | Summary with a by-language bar and any running install; package managers and shared caches table; dependency folders table with selection; toolchain versions; suggestion switches. |
| AI | Coding-tool cards; local models table; provider status grid. |
| Network | Quality card with latency graph; speed card with test history; a traffic explorer with three views of the same data (by app, by site, by connection), each row expandable into the other dimension, with rate now, total in range, share, first and last seen, protocol and port; usage totals per day, week and month by interface and by app; drops; Wi-Fi, addresses and public address cards. |
| Detail: CPU, Memory, Network connections, Worktree, Container | Larger versions of the panel content with tables and history. |
| Settings | Sections in a sidebar. Privacy lists every outbound connection with its own switch, permissions with their reasons, and the user's data. |
| Alerts | Rule list and an editor built as a sentence: When … of … is … for at least …; Then …; But not …; with a preview. |

## 9. Components

- **Owner row:** 26 pt tile, name with an optional qualifier in `text3`, a figure on the right, a 4 pt share bar below.
- **Vital card:** label and a note on one line, the value with its unit, a sparkline flush with the card's bottom edge.
- **Bars:** 4 pt (8 pt for emphasis), track `cardStrong`. A composition bar is 14 to 26 pt with 2 pt gaps.
- **Chips:** 20 pt capsules, 11 pt semibold: neutral, outline, accent, ok, warn, critical.
- **State dot:** 7 pt. Running pulses; idle is solid; stopped is hollow.
- **Finding card:** icon, title, one supporting line. Attention findings are tinted; informational ones are plain cards.
- **Tables:** 11 pt header in `text3`, hairline rows, numbers right-aligned, hover tint, selected row tinted with the accent.
- **Charts:** drawn with Canvas. One real sample per step, a 1.3 to 1.7 pt line, an area fill at 15 to 20%, three faint grid lines on large charts, hover scrubbing with value and time, and a text equivalent for VoiceOver.
- **Lists keep their order** until a new rank has held for several samples.

## 10. States

| State | What the user sees |
|---|---|
| Empty | What is being looked for and one next step. |
| Loading | Skeleton rows and a short line saying what is being read. |
| Stale | The last values at reduced opacity, a "stale since 14:48" chip, and Retry. |
| Unavailable | A dash and the reason in plain words, for example "macOS 27 does not report CPU power to apps on this chip." |
| Estimated | The value prefixed with ≈, in `text2`, with a chip saying it is an estimate. |
| Paused | Live values continue; history shows a gap. |
| Failed | What failed and Retry. Three failures in a row become Stale. |
| Needs permission | A dash and one button that explains and asks. |

## 11. Accessibility and language

- Full keyboard use. Focus rings: 2 pt accent, offset 2 pt.
- VoiceOver labels and values for every control, row and graph.
- Reduce Motion, Reduce Transparency and Increase Contrast are respected.
- Text contrast 4.5:1 or better. Colours that must be told apart also differ in lightness. Never colour alone.
- English first. Every string localisable. Layouts must work right to left.

## 12. Writing

- **Less text.** The interface speaks in labels and numbers. A panel carries at most one sentence of prose, and that sentence is the finding. No explanatory lines under tables, no captions that restate a title, no instructions. An explanation that is still needed goes into a tooltip or a small information popover.
- Labels are one or two words. A supporting line is a fact ("5 containers"), never a description.
- Sentence case. Plain words. Say what happened and what the user can do.
- Give the entity and the numbers: "Swap grew 6 GB since Simulator launched."
- Units always shown: `%`, `GB`, `MB/s`, `W`, `°C`, `ms`. Durations as `2 h 14 m`.
- A destructive action ends with an ellipsis and opens a confirmation that lists exactly what will be removed.

## 13. Visual quality bar

The app should look like a precise instrument, not a dashboard. What that means in practice:

- **Light and depth.** Glass has a bright top edge and a faint lower edge. Cards are barely there. One soft shadow under a panel, none inside it.
- **Graphs are the decoration.** No ornament elsewhere. An area fill is a vertical gradient from the hue at about 30% to clear. The newest point of a live line carries a small dot with a halo in the same hue. Lines have round joins.
- **Scale contrast.** One large figure per panel, in the module hue, then everything else small and quiet. Units are small and close to the value.
- **Rhythm.** Everything sits on the 4-point scale. Edges align across sections; a row's figure column lines up with the rows above and below it.
- **Tinted identity.** Each panel's header tile sits on a very soft glow of its module hue, the only place the hue appears outside graphs.
- **Rings and bars.** Rings have round caps and a subtle gradient along the stroke. Bars animate from their previous width.
- **Living details.** Running dots pulse, the glyph's liquid settles once when its panel opens, numbers roll. Each motion is small, and each stops under Reduce Motion.
- **Symbols.** SF Symbols in hierarchical rendering, medium weight, sized to the text beside them.
- **Empty space is fine.** Do not fill a quiet panel with text.

## 14. Checklist before a screen is called done

1. Looked at in light and dark, with a screenshot saved.
2. Widest possible values do not wrap, clip or shift the layout.
3. Measured, estimated and unavailable all render correctly.
4. Empty, loading, stale and failed states exist.
5. Hover, pressed, focus and disabled states exist on every control.
6. Keyboard and VoiceOver work.
7. Reduce Motion, Reduce Transparency and Increase Contrast were tried.
8. Spacing, radii and type sizes come from the tokens.

## 15. Signature features

These are what make Sightglass more than a set of gauges. Each one answers a question instead of showing a number, and each rests on data the engine already records. Anything that is a forecast is labelled an estimate.

### 15.1 The living glyph

The menu bar glyph is itself a gauge. The liquid line sits low when the Mac is idle and rises with overall pressure (the highest of CPU, memory pressure and thermal state, each scaled 0 to 1). Its wave is flat when nothing is happening and livelier under load. Colour appears only for attention. A glance at the menu bar tells the state of the machine with no digits at all. Under Reduce Motion the level still moves; the wave does not.

### 15.2 Rewind

Every graph has the playhead of section 7.1.1. Rewind goes further: a play control in the Overview panel and the Timeline replays the last hour of the whole machine at speed (×30, ×120), with every figure, owner list and strip moving together, like scrubbing a recording. Space plays and pauses; the arrow keys step.

### 15.3 Why

One control in the Overview panel and one command, `sightglass why`: "Why is it slow?", "Why is it hot?", "Why is the battery draining?", "Why is the disk filling?". The answer is a short cause chain drawn as linked chips, read left to right, each chip a measured fact with its number and time, for example: fans 4,100 rpm ← 91 °C ← Spotify 114% of a core for 12 minutes. The chain is built by fixed rules over recorded history; every chip opens its evidence. When the data does not support an answer, it says so.

### 15.4 Normal for this Mac

Sightglass learns each app's own usual range from its history on this machine (median and spread by hour of day). Values outside it are marked quietly: "2.1× its usual memory", "first time above 80% for 10 minutes". The baseline is shown as a soft band behind an owner's line. This is arithmetic on local history, not a model, and each mark shows the numbers behind it.

### 15.5 Receipts

When a piece of work ends, Sightglass can say what it cost: a build, a test run, a container pull, an agent session, or a whole day in one worktree. A receipt lists duration, core-time, peak memory, energy, data transferred and bytes written, with the same figures for the previous similar run beside them. Receipts appear in the Developer panel, in the worktree and agent views, and from `sightglass receipt`. Agent sessions get one automatically when they end.

### 15.6 Lens

A global shortcut opens a small glass card for the app in front: its CPU, memory, energy and network now, its last hour as four small lines, whether that is normal for it, and what it belongs to (worktree, container, agent). It closes on Esc. Nothing needs to be found in a list.

### 15.7 Battery impact

On battery, each owner's row in the Power panel can show the estimated time its current draw is costing ("≈ 38 min"), from its share of measured system power. It is an estimate, marked as one, and hidden when system power is unavailable.

### 15.8 Share a moment

Any selected stretch of the Timeline, or any receipt, can be exported as one clean image or a JSON file: the graph, the top owners, the numbers and the time range. It is meant for bug reports and pull requests. App names can be hidden before export; nothing is uploaded.

## 16. Visual styles and detail

Sightglass shows before it states. Every figure keeps its number, and every number now has a shape beside it that can be read without reading the digits: a level, a share, a trend, a composition. The shapes are the decoration (section 13); nothing is added that does not carry data. The look is selectable, but only through the tokens: a view asks for "the CPU hue", "the graph style", "the figure font", never for a colour or a curve of its own.

### 16.1 Appearance (whole app)

| Setting | Choices | What changes |
|---|---|---|
| Theme | **Glass** (default), Solid | Panels on the system glass, or on the opaque `surface` with the same 1 pt edge. Solid is also what Reduce Transparency gets. |
| Palette | **Spectrum** (one hue per resource, section 3.1), Mono, System accent | Spectrum keeps the table in 3.1. Mono uses one blue and tells resources apart by lightness only (every pair at least 6 L* apart). System accent does the same from the user's accent colour. Amber, red and the heat gradient never change: they mean attention and temperature in every palette. |
| Graph style | **Area** (gradient fill), Line, Bars, Step | Every live graph and sparkline, in panels, cards and the menu bar. Bars draw one bar per bucket (at most 60); Step holds each sample flat until the next, which is the most literal reading of one-sample-per-step. |
| Density | **Regular**, Compact | Compact takes 4 pt off the panel padding and section gaps, 25% off graph heights and shows four owner rows instead of five. Type sizes do not change. |
| Figures | **Standard**, Rounded, Monospaced | The design of the digits in values only (labels stay in the system font). All three are tabular, so widths stay fixed. |

The current look lives in one place (`Look`, read by `Tokens`). Tokens read it without registering with Observation (they are read hundreds of times per update); each panel's root and the Settings window read it once, observed, so a change rebuilds the open panel at once. The main window picks a change up on its next update. A panel opened after a theme change opens in the new theme.

### 16.2 Menu bar item styles (per item)

Every item, and every cell of the combined item, is one **metric** drawn in one **style**. All styles are drawn by the same bitmap renderer (section 6, `docs/overhead.md`), each has a fixed width computed from its worst case, and each works as a template image (monochrome, tinted by macOS) and in colour.

| Style | Drawing | Offered for |
|---|---|---|
| Value | Label and number, as before. | every metric except overall pressure |
| Graph | A 46 pt (40 compact) area sparkline of the last minute, one sample per point, with the number beside it. Network draws a mirrored graph: download above the centre line, upload below. | CPU, GPU, memory, rates, temperature, power |
| Bars | CPU: one 2.5 pt bar per core, performance cores then efficiency cores, a 2 pt gap between the clusters. Memory and disk: one level bar. | CPU, memory, disk |
| Ring | A 15 pt ring filled to the value with round caps; the number is optional. | CPU, GPU, memory, disk, battery |
| Split | Download over upload as two small lines of 9 pt digits. | network |
| Segments | Memory: a five-part pill of its composition (app, wired, compressed, cached, free). Battery: a battery outline filled to its level, with a bolt while charging. | memory, battery |
| Level | The Sightglass glyph as a gauge (15.1). For the overall item, the liquid follows overall pressure; for a module, its own figure. | overall pressure, CPU, GPU, memory |
| Dot | One state mark: a small dot whose fill steps with the level, amber when it needs a look, a red triangle when critical. | every metric |

Options per item: **label** on or off, **unit** on or off, **number** on or off (for graphic styles), **compact** or regular width, and **colour**: monochrome (always a template image), module tint (the graphic in the resource hue, text in the menu bar's label colour), or attention only (a template until something needs attention; the default). The combined item is made of one to four cells, each with its own metric, style and options; the default is Level (no number), CPU core bars, memory segments and a network graph, each with its number and no label; Value stays a style for every metric, and a user who had picked other values in the older three-column setting keeps them. "Glyph only" keeps working and shows the first Level cell alone.

Rules that do not change: with fixed widths (16.5) the width depends only on the settings, never on the value; an unavailable reading is a dash (Value), an empty track (Graph, Bars, Ring, Segments, Level) or a hollow dot (Dot), never a zero-height bar that reads as 0; an estimate keeps its ≈ in the number and draws its graphic at 60% opacity. Graph cells keep the last 60 samples of their metric in a small ring inside the status bar controller (480 bytes per metric); nothing else is recorded for the menu bar.

The Settings window has a live preview of every enabled item, drawn by the real renderer at the real size from the same snapshot and history the status items use, on a strip in the menu bar's appearance, so what is picked is exactly what the menu bar shows. Each item row opens to its editor: metric, style, the option checkboxes and the colour choice; the combined item lists its cells with add and remove.

### 16.3 Panel components

| Component | What it shows | Where |
|---|---|---|
| Arc gauge | A 270° arc with a gradient stroke along the arc and round caps; the value inside; a small tick at the highest value of the last hour (from the in-memory history). | CPU hero, GPU card |
| Ring | A 360° ring with the same stroke; small rings sit at the top right of overview cards. | Overview cards, battery |
| Core map | Cores as equal rounded cells grouped by cluster (performance first, a wider gap between clusters), each filled from the bottom to its load in the cluster hue, the fill more opaque as load rises; a thin line under each cluster for its frequency, read from IOReport only while a CPU view is open, and drawn only when it is read. Two flat layers per cell, no gradient or border: it redraws every second. | CPU |
| Owner row | The real app icon (or a drawn symbol), name, figure, a gradient share bar, and a 44 × 14 pt trend of that owner's last minute. Trends come from a bounded per-owner ring (at most 24 owners per resource, 60 s) fed by the process sweeps the engine already does. | CPU, memory, disk, power, overview |
| Composition ring | Memory as a segmented ring (app, wired, compressed, cached, free) with the used figure in the centre; pressure as an outer arc in three zones with a marker; swap as a thin inner arc. | Memory |
| Mirrored graph | Download above a centre line, upload below, each with a gradient fill and a glowing newest point. | Network, disk activity |
| Dual micro-bars | Two 3 pt bars per row, down over up, on the panel's shared scale. | Network interfaces and apps (per-app traffic comes from the network monitor while a network view is open) |
| Glass tank | A horizontal sight glass per volume: a liquid fill for used space, a lighter band for purgeable space, a bright meniscus line at the liquid's edge and a highlight along the glass. The meniscus leans a little differently each time the level changes (free space is read every 30 s), so it moves with the liquid and the card never redraws on its own; it stands still under Reduce Motion. (A meniscus stepping every second doubled the disk panel's cost.) The tank is the product's own motif and is used for volumes only. | Disk |
| Heat strip | A cool-to-hot gradient track (memory hue to heat to critical) with a marker at the reading. 60 °C and above shows the marker filled. | Power and heat |
| Battery ring | A ring at the charge level; while charging, a brighter band steps around the ring once per sample (still under Reduce Motion), and a bolt sits in the centre. | Power and heat |
| Drawn symbols | The glyph and its states, worktree, container, agent and port, drawn on the glyph's 24-unit grid with its 1.6 pt stroke, for what SF Symbols lacks. | Owner tiles, gallery |

Owner rows compare their content and redraw only when the process sweep or their trend changes, not on every one-second snapshot. Every graph uses the graph style of 16.1, round joins and caps, a haloed dot on the newest sample, and hover scrubbing: a hairline, a dot on the line and a small label with the value and the time. SF Symbols are drawn hierarchically; symbols that represent a level take it as a variable value (battery); a symbol bounces once when its state changes. Nothing loops: a looping animation re-renders the whole panel every frame (section 7, `docs/overhead.md`), and the budget wins. Under Reduce Motion even the one-shot effects are off.

Prose stays as in section 12: labels of one or two words; explanations in tooltips.

### 16.4 Proof

Any file can add a view to the render: subclass `GalleryEntries` and return `GalleryEntry` values (name, size, panel or window frame, a builder that gets the model and colour scheme); each becomes `<name>-dark.png` and `<name>-light.png`. `SightglassApp --render <folder> --gallery` writes, from live data: every menu bar style of every metric in dark and light, with each colour option and the three value states; and every panel in each theme, palette, graph style, density and figure setting. A screen is not done until these images have been looked at (section 14).

### 16.5 Grouping and spacing

macOS puts its own gap between separate status items, and it is wide. In **group mode** (the default) every enabled module is drawn as cells of one status item, so the spacing is ours; each module's cells still open its own panel (a click is hit-tested to the cell under the pointer, the nearer cell between two), and an open module's cells carry the open highlight. Separate items remain an option ("Group" off).

| Setting | Choices | Default |
|---|---|---|
| Gap between cells | Tight 4, Regular 8, Wide 14 pt, or a slider from 0 to 20 pt | Tight |
| Padding inside a cell | 0 to 8 pt on each side | 1 pt |
| Width | Fit the value, or fixed for the widest value | Fit |
| Labels | Off, short ("CPU"), or the metric's SF Symbol | Short |

Fit is the tightest: digits are tabular, so a one-digit change moves the cells to its right by at most one digit's width; fixed never moves and is wider most of the time. The trade-off is in the Width control's tooltip. The item's length is set only when its width changes. The Settings preview draws the items from the same layout code as the status bar, fitted to the same snapshot, with the system's gap between separate items. Tests cover every combination of mode, gap, padding, width and labels with worst-case values in all three value states.

### 16.6 Apps and processes

Every owner list (CPU, Memory, Disk, Power, Overview) has an **Apps | Processes** switch in its title. Apps is the owner list of section 7. Processes shows one row per process: the owning app's icon (a terminal symbol for a process with no app), the process name and pid, its figure, a one-minute trend and a share bar, busiest first. A last row, "N more processes", carries what the listed rows leave out, so the rows add up to the owners' total; in CPU and Memory the unreadable-system remainder row stays under it. Tapping an app row opens it in place to its busiest processes; tapping again closes it.

The engine builds the per-process list only while a Processes view or an opened app row is on screen (`Sampler.setProcessListActive`, counted per view), from the same sweep and the same window as the owner rows, so an app's processes add up to the app. It keeps the 200 busiest; the true count travels with the list and the "more" row is drawn from the owners' totals, so a capped list is never shown as the whole. A figure not yet measured for a process (seen once) is a dash, never zero.

Single processes are live only. In a history range (6 h, 24 h, 7 d, 7.1.1) the graphs, hero and Apps rows follow the range; the Processes view keeps showing the current processes, because per-process history is not recorded.

### 16.7 A panel you compose

The combined item's panel is a list of blocks you edit. The default is the Overview of section 7: four vitals cards in two columns, the essentials line, apps by CPU, and the own-cost line with Rewind and Why.

| Block | Options | Sizes |
|---|---|---|
| Module summary (CPU, GPU, Memory, Network, Disk, Power and heat, Developer, AI) | — | small (two share a row), medium, large (taller graph) |
| Graph | series (any recorded vitals series), style (as in Appearance, area, line, bars, step), range (Live to 7 d) | small (two share a row), medium, large |
| Owner list | CPU, memory, network or energy; apps or processes; 3 to 10 rows | — |
| Facts | per module | — |
| Current finding, internet quality, essentials line, own cost | — | — |

The pencil button in the panel's header opens edit mode. Each row there has a drag handle, a size, options and remove; Add opens a picker grouped by module; Done saves and Cancel discards. Settings › Menu bar › Panel holds the same editor beside a live preview, with Reset to default. The layout is stored with the other style settings, so the settings export carries it; with no saved layout the panel is the default.

Module panels keep their header figure; their other sections (graph, cores, facts, apps and processes, GPU, volumes, activity, battery, temperatures) can be hidden and reordered in Settings › Menu bar › Module panels. A section added in a later version appears, shown, at the end.

Only blocks in the layout exist as views, so a block that is not there reads nothing. A graph block on a recorded range loads its series only while the panel is open. Developer and AI summaries come from the owner rows the engine already has; their facts blocks start their stores only while shown, as the internet block does with the network probe.
