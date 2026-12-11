# Recommended settings for your PC

larp can look at your PC and propose the settings that players with the same kind of hardware report as working best. **It never changes anything by itself**: you see every line (current value, proposed value, reason) and choose.

## How you are asked

- **First start of a new install** (no `settings.ini` yet): once the game takes input, a panel shows *Recommended settings for this PC* with your card, its memory, system memory, processor threads, Windows version and display, then the lines that would change and three buttons: **Apply**, **Not now**, **Never ask**. The cursor starts on *Not now*; Esc / B is *Not now* too.
  - *Apply* writes the lines, exactly as if you had set each row in F10.
  - *Not now* changes nothing and asks again at the next start.
  - *Never ask* changes nothing and is remembered (`recommend_prompt = never` in `menu_style.ini` beside `settings.ini`). Writing that line yourself before the first start turns the question off; there is no environment variable for it.
- **Any time:** F10 > **Recommend settings for my PC** (Display tab of the new look, end of the Picture page of the classic panel). It shows the same review with **Apply** and **Cancel**.
- **Command line:** `larp.exe recommend [<game exe or folder>]` prints the proposal with the source of each line and changes nothing; `larp.exe recommend --apply` writes it.

An option that an environment variable or the command line fixes (`LARP_UPSCALER_SCALE`, `--stream-budget`, the `--console` the `series-s.cmd` / `series-x.cmd` launchers pass) is shown as fixed and left alone; for the console the advice names the launcher to start instead.

Only options you can see in F10 and `settings.ini` are proposed. Everything outside larp (the NVIDIA driver's shader heap, OptiScaler, MFG Unlocker, Lossless Scaling, the Windows page file) is **advice text**, never an action.

## What is detected

| What | How | Used for |
|---|---|---|
| Graphics card, vendor | DXGI, the high-performance adapter larp itself picks | family (RTX 20/30/40/50, RX 6000/7000/9000, Arc A/B) |
| Card memory | the adapter's dedicated memory | tier: under 6, 6, 8, 10–12, 16+ GB |
| System memory, logical processors | Windows | advice at 16 GB or less, 8 threads or fewer |
| Windows 10 / 11, Wine/Proton, Steam Deck | build number, Wine's `ntdll`, `SteamDeck=1` | shown; Steam Deck gets no proposal |
| Display size, refresh rate, HDR | DXGI output, current display mode | 1440p output only on a 16:9 display of 1440p or more; refresh and HDR are shown, no setting follows from them |

## The table

The one finding that shapes it: **the game runs at about 20 to 30 frames a second on every card**, from an RTX 2070 to an RTX 4090, and the processor is the limit. Upscaler mode and output size barely move the frame rate (4 independent reports), so they are chosen for picture quality and card memory, not speed.

Confidence: **high** = 6 or more independent reports or larp's own measurements; **medium** = 3 to 5; **low** = 1 or 2, or carried over from the neighbouring class.

| Card memory | Console profile | Output size | Upscaler mode | Texture detail | Frame generation | Stream budget | Shader heap (NVIDIA, advice) |
|---|---|---|---|---|---|---|---|
| **under 6 GB / 6 GB** (RTX 2060, 3060 laptop) | Series S — *low*, 3 reports + docs | 4K → 1080p | left at default (performance) | 2 levels down — *low* | left off (base rate under 20) | default — *high* | 1024 |
| **8 GB** (RTX 3060 Ti, 3070, 4060, 5060, RX 6600, 9060 XT 8 GB) | Series S — *high*, 10+ reports; Series X gives 2 to 12 fps | 4K → 1080p — *medium* | balanced — *high*, pinned preset + 6 confirmations + 4 | 1 level down — *high* | left as it is (2 reports of a lower base rate with it) | default — *high* (larp findings) | 1024 — *high*, 5 reports, 2 fixed crashes |
| **10–12 GB** (RTX 3080, 3080 Ti, 3060 12 GB, 4070, RX 6700 XT) | Series S — *medium*, 5 reports (2 run Series X on an RTX 4070) | 1440p on a 16:9 1440p+ display — *high*, 7 reports | quality — *high*, 8 reports | left as it is | 2x on RTX 40/50 and Radeon, if not set — *medium*, 6 reports | default if above half the card | 1024 under 11 GB, else 2048 — *low* |
| **16 GB and more** (RTX 4070 Ti Super, 4080, 4090, 5070 Ti, 5080, RX 7800 XT, 9070 XT) | left as it is (reports split) | 1440p on a 16:9 1440p+ display (keeps explicit 4K on 4K displays; default still gets 1440p) | quality | left as it is | 2x on RTX 40/50 and Radeon, if not set | default if above half the card | 2048 — *low*, 2 reports |

Rows that are the same for every class:

| Setting | Proposal | Source, confidence |
|---|---|---|
| Frame-rate cap | none | reports split between 30 (3) and 60 (pinned preset, 5) |
| Motion blur | none | preference; 5 shared configs turn it off |
| Reflex | none (default on) | disputed |
| VRAM limit (`card_budget`) | default, if set above the card's memory | v1.3.0 release notes |
| Global illumination | high, only if set to *ultra* on an RX 9000 | v1.3.0 release notes (triangle artifacts on cars) — *low*, 1 source |
| Frame generator | none (the default picks DLSS where the card has it, else FSR) | — |
| RTX 20 / 30 | no frame generation proposed | no DLSS frame generation of their own; reports of the built-in 2x at a base under 25 are poor |

### Never proposed

- **A stream budget above the layer's own.** On 8 GB cards the community's values run from 2000 to 4500 MB and contradict each other; larp's own findings are that a budget above the card's share ends in eviction and a frame-rate collapse, and one under the title's pool starves streaming (stuck menus, a "TileHeap full" crash below about 2500). Left at default, larp takes a third of the card's memory.
- **OptiScaler on Radeon.** It is the route several Radeon players use for frame generation, and also the source of device-removed crashes right after loading, an "upscaler off before loading" workaround, and black flicker when it runs beside larp's own frame generation. It is the player's own install: larp mentions it as a warning only.
- **MFG Unlocker, OptiScaler, Lossless Scaling, DLSS presets forced from outside.** Not shipped with larp, so never part of a proposal.
- **Series X or 4K on 12 GB or less**, **ultra-performance upscaling** (blue shoreline artifacts reported), **1 screen-space sample** (blocky sun shadows reported).

### Cards without a proposal

| Card | What you get |
|---|---|
| GTX and other NVIDIA cards without ray tracing, Radeon before the RX 6000 | advice only: release builds do not start |
| Intel Arc A-series | advice only: lacks a D3D12 feature larp needs |
| Intel Arc B-series | the row for its memory, with a note that only the Arc test build supports it (no reports yet) |
| A processor's own graphics picked instead of the card | advice: set `larp.exe` to *High performance* in Windows graphics settings |
| Steam Deck | advice only: no reports yet |
| Linux / Proton | the same rows as Windows (2 reports, no numbers) |

## Sources

- The **settings-by-spec** forum of the LarpCity community: all 170 threads, read on 2026-12-09.
- `docs/setup-and-quickstart.md` (launcher by card memory), the v1.3.0 release notes (Radeon known issues, 8 GB cards), and larp's own stream-budget findings (#4320, #4414).

### Credits

The table rests on what these players measured and wrote up in settings-by-spec. Thank you:

Bob (the pinned RTX 4060 preset), Tissma, absolute974, dinkz, i_love_me, greendope, ProcyonVan, maraciuca, neru21, kman, cookie, Felizardo, GhostEmu, kurotodev, ken, 5mso, un_registered, gabo, larper1, juwe1, BeaverBrown, Ben, Kwoopy, grzyb3k00, BrotulaGoblin, bazq, Malo, makifushi, StargazerBittern, kumul, JonnyF, ST4R20RD, Slingevent, domino, Nando, Ashisonline, kenaz, sleemo, sasa, Lander, DiatonicBoa, B1rd, hmls, DuckJunco, XeroxHood, Blackthoven, Hooligan, Lorz, Gust, Teoras, snip3x, senS1312, LightFeather, Lighter, xsii_y, lopez, z_cell, brnfhz, suaz, Mykro, pendrzz, everbane, trippn, gabwzn, MorphoHamster, Huhuhu, Abdo, MaxGabi9, Laavi, kob.

If your card is missing or a row is wrong for you, post your settings and numbers in settings-by-spec: a row moves when independent reports agree.
