# Ahly: elder app design spec

Last updated: 2026-11-27. For whoever builds the elder app UI in `ios/`. Every decision here was made with the owner; do not redesign without asking. Open `mockup-fitness.html` in a browser to see the target (it animates the ribbons).

## Files in this folder
| File | What it is |
|---|---|
| `mockup-fitness.html` | Reference mockup: idle, listening, talking states at real iPhone width |
| `AppIcon-1024.png` | Elder app icon: square, opaque, iOS adds the corner mask. Drop into the asset catalog's AppIcon |
| `AppIcon-family-1024.png` | Family app icon, same format |
| `cup-only.png` | Transparent cup for the main screen (asset catalog image set) |
| `ahly-icon.png` | Rounded icon preview used by the mockup only |
| `make_icon.py` | Regenerates the three PNGs from `cup-source.webp` (needs Pillow) |
| `cup-source.webp` | Cup source image (Shutterstock preview, see blocker below) |

## Principles
- Three things on screen at most: the cup, one status word, two buttons. No subtitles, no transcript.
- Big, bold, high-contrast text. Every state change shows in both color and words, never color alone.
- Nothing new to learn: buttons say what happens, icons back up the words.

## Name and brand
- Name: **Ahly** (Arabic for "my family / my people").
- Wordmark: Pacifico (Google Fonts, SIL Open Font License, bundle the .ttf), in terracotta. Only for the wordmark, never for UI text: script is hard to read for older eyes.
- App icon: `AppIcon-1024.png`, a traditional Lebanese finjan with a poured latte-art heart on the coffee, on amber (changed from melon on 2026-11-28).
- Family app icon: `AppIcon-family-1024.png`, two of the same finjans (coffee shared with family) on terracotta `#B9472A` (chosen 2026-12-13; melon and sage were tried). The family app uses the same colors and SF Pro Rounded type, with titles in the 40pt heavy title style.
  - **Blocker before shipping:** the cup comes from a Shutterstock preview (image 2160484063, low resolution, unlicensed). License it, get the full-resolution file, replace `cup-source.webp` with it and rerun `make_icon.py` (adjust the crop boxes). Until then the icon and cup look slightly soft, fine for development.

## Colors
| Token | Hex | Use |
|---|---|---|
| melon | `#FFD4B8` | App background, icon background |
| terracotta | `#B9472A` | "Let's chat" tile, wordmark |
| amber | `#F0A13A` | "Show me" icon circle |
| deep red | `#9E1F1A` | Active chat state ("Stop chatting") |
| ink | `#2A1610` | All text on light surfaces |
| white | `#FFFFFF` | "Show me" tile, text on terracotta / deep red |
| blush | `#FBE6DF` | Ahly Family background (web demo since 2026-12-13; the iOS family app still uses melon). Olive and sage were tried and rejected |
| amber page | `#F3C77E` | Web demo landing page around the phones (2026-12-13). Rejected: espresso, gray, khaki, beige; dusty rose was the runner-up |

No cream or beige anywhere. Avoid blue/purple pairs and pale greys.

## Type
- UI text: SF Pro Rounded (`Font.system(..., design: .rounded)`).
- Title (status word): 40pt heavy (800), tracking -0.8.
- Tile labels: 34pt heavy (800), tracking -0.5 (raised from 30pt on 2026-11-27).
- Must scale with Dynamic Type; test at the largest accessibility size.

## Main screen (Apple Fitness style)
Reference: `mockup-fitness.html`. Top to bottom on melon:
1. Status word as a large left-aligned title, top-left, like an Apple large title.
2. The cup (`cup-only.png`), centered in the remaining space, about 70% of screen width (owner asked for it a bit bigger on 2026-11-27).
3. Two square tiles side by side: "Can you help me?" (left) and "Show me" (right), 12pt gap, 16pt side margins.
4. Under them, a wide "Let's chat" bar across the full width, 12pt gap, safe-area padding below. Changed from two tiles to three buttons on 2026-11-27 (owner approved mockup "Ahly Three Buttons").

States:
| State | Title | Cup | Chat bar |
|---|---|---|---|
| Idle | "Hello!" (later: the elder's name, e.g. "Hello, Teta!") | Still | "Let's chat", terracotta, `mic.fill` |
| Listening (elder's turn) | "I'm listening…" | Still | "Stop chatting", deep red, `stop.fill` |
| Talking (Ahly's turn) | "Talking…" | Ribbons rise | "Stop chatting", deep red, `stop.fill` |

Rising ribbons replace the old orb and the earlier steam capsules: they tell the elder whose turn it is. Two thin white curls rise from the coffee, each drawing itself upward and fading out.
- Shape (in a 120x70 box, sitting just above the cup rim): `M45 70 C30 50 60 40 45 20 C38 10 50 4 48 0` and the same curve shifted 30 to the right (`M75 70 C60 50 90 40 75 20 C68 10 80 4 78 0`).
- Stroke: white, 5pt, round caps, no fill.
- Motion: a 90pt visible segment travels from the bottom of the curve to the top (dash 90 / gap 200, offset 90 to -150) over 2.6s, ease-in-out, looping. Opacity goes 0 to 0.9 in the first 30%, then fades back to 0 by the end. The second ribbon is delayed 1.3s.
- Only visible while Ahly is talking; hidden when idle or listening.
- Reduce Motion: show both curves fully drawn at 0.6 opacity, no animation.

## Tiles
- Square tiles (width to height 1), 30pt corner radius, 18pt padding, no shadow: color contrast against melon carries them, as in Apple Fitness.
- Icon in a 68pt circle at the top-left; label at the bottom-left, 34pt heavy, tight tracking (-0.5), at most two lines ("Can you / help me?"), shrinking to 75% before truncating.
- Wide tiles are bars: at least 112pt tall, icon circle on the left, label beside it on one line. Used for the chat bar, "Stop helping" and the camera's "Done".
- "Can you help me?" tile: amber, ink text, icon circle in 45% white with an ink `iphone`. Opens guided mode straight away: Ahly asks what she needs, then asks to see her screen.
- Chat bar: filled terracotta (deep red while chatting), white text, icon circle in 22% white.
- "Show me" tile: white, ink text, amber icon circle with an ink `camera.fill`.
- Labels: "Can you help me?", "Show me", "Let's chat" / "Stop chatting". Never "Camera".

## Camera screen
- Ahly says out loud: "What would you like to show me?" The same sentence is shown at the top in 26pt heavy.
- Live camera view fills the middle, rounded corners.
- One full-width tile at the bottom: "Done" (terracotta, same tile style but wide). Nothing else.

## Accessibility checklist
- VoiceOver labels match the visible words; the cup is decorative (hidden) except that the status word announces state changes.
- Touch targets are far above 44pt; keep them that way at every text size.
- Contrast: white on terracotta and deep red, ink on white and melon all pass AA for large text.

## Build notes (SwiftUI)
- Put the colors in the asset catalog as named colors (`Melon`, `Terracotta`, `Amber`, `DeepRed`, `Ink`) and use them by name. Light appearance only: the app keeps melon in dark mode too.
- Fonts: `.font(.system(size: 40, weight: .heavy, design: .rounded))` and similar; use `relativeTo:` so Dynamic Type still scales. Pacifico only appears in the wordmark, so bundle it only if a screen shows the wordmark.
- Tiles: a `LazyVGrid` with two flexible columns, or an `HStack` of two `.aspectRatio(1, contentMode: .fit)` buttons. At the largest text sizes, stack them vertically instead of shrinking text.
- Ribbons: two `Path`s built from the curves above, stroked with `.trim(from:to:)` animated upward (or a dash phase animation), plus opacity, repeating forever with the second delayed. Drive them from the voice session's "assistant speaking" state. Respect `@Environment(\.accessibilityReduceMotion)`.
- The title text is the state indicator; it should come from the same state that drives the tile, so they never disagree.
- Camera tile opens the camera screen; when it appears, Ahly speaks the question. "Done" returns to the main screen with the chat still running.

## Decisions and rejected options
- The old orb/circle in the middle is gone: replaced by the cup plus rising ribbons, which carry whose-turn-it-is.
- Talking indicator: owner picked rising ribbons over blurred steam capsules, flow waves, voice bars, and breathing dots.
- No subtitles or transcript on screen.
- No cream or beige backgrounds (owner finds them generic); melon instead.
- Script fonts are banned for UI text; Pacifico is wordmark only.
- Rejected button styles: flat stacked slabs, tactile 3D pills, call-style circles, and a "refined" white card with ring icons. Owner picked Apple Fitness-style square tiles.
- Rejected icons: hand-drawn SVG finjans. Owner wants the exact cup from the reference image, with a slightly irregular, poured-looking heart on the coffee.
- Name "Elderly" was rejected as offensive; "Ahly" chosen.
