---
version: alpha
name: Ember Ribbon
description: "A warm-black listening stage lit by one signature: layered molten sound ribbons running violet → magenta → coral → orange → gold, each with a white hairline crest. The ribbons appear large once per screen and thin everywhere else, as dividers, progress and meters. Rounded heavy type, amber primary actions, flat geometric cover art and cocoa surfaces keep the rest disciplined."
colors:
  primary: "#FFC56B"
  accent: "#FF7A1A"
  dark:
    canvas: "#0C0807"
    surface: "#1B1311"
    surface-hi: "#2A1C18"
    hairline: "#FFFFFF14"
    glass: "#FFFFFF1F"
    text: "#FFF3EA"
    secondary: "#B39A8E"
    gold: "#FFC56B"
    orange: "#FF7A1A"
    coral: "#FF4D5E"
    magenta: "#E0348F"
    violet: "#7A3BFF"
    strand-track: "#FFFFFF1C"
typography:
  figure: { fontFamily: SF Pro Rounded, fontSize: 56px, fontWeight: 800, lineHeight: 1.0, letterSpacing: -1.6px }
  display: { fontFamily: SF Pro Rounded, fontSize: 38px, fontWeight: 800, lineHeight: 1.08, letterSpacing: -0.8px }
  title: { fontFamily: SF Pro Rounded, fontSize: 26px, fontWeight: 800, lineHeight: 1.1, letterSpacing: -0.5px }
  section: { fontFamily: SF Pro Rounded, fontSize: 21px, fontWeight: 800, lineHeight: 1.15 }
  button: { fontFamily: SF Pro Rounded, fontSize: 16px, fontWeight: 700, lineHeight: 1.0 }
  row-title: { fontFamily: SF Pro Rounded, fontSize: 15.5px, fontWeight: 700, lineHeight: 1.2 }
  chip: { fontFamily: SF Pro Rounded, fontSize: 13.5px, fontWeight: 700, lineHeight: 1.0 }
  meta: { fontFamily: SF Pro Rounded, fontSize: 12.5px, fontWeight: 500, lineHeight: 1.3 }
  eyebrow: { fontFamily: SF Pro Rounded, fontSize: 11px, fontWeight: 700, lineHeight: 1.0, letterSpacing: 1.4px }
  tab: { fontFamily: SF Pro Rounded, fontSize: 10.5px, fontWeight: 600, lineHeight: 1.0 }
rounded:
  art-row: 14px
  tile: 18px
  mini-player: 20px
  stat-tile: 22px
  card: 30px
  hero: 34px
  pill: 9999px
spacing:
  margin: 16px
  hero-padding: 18px
  tile-gap: 8px
  row-gap: 12px
  section-top: 24px
  section-bottom: 12px
  chip-height: 36px
  button-height: 46px
  strand-height: 12px
  bottom-inset: 170px
---

# Design System: Ember Ribbon (iOS)

All dimensions are iOS points (front matter writes `px`; 1px = 1pt). Reference device: iPhone 17 Pro, 402pt wide. Dark mode only. Every name, cover and number is fictional; all artwork is drawn procedurally.

## 1. Visual Theme & Atmosphere

Ember Ribbon is a dim room with one thing glowing in it. The canvas is a **warm black** (`#0C0807`), never neutral grey or pure `#000`, with one faint radial glow from the top edge (22%, 420pt radius). On that stage sits the signature: **molten sound ribbons**. Six or seven sine bands that swell and thin along their length are stacked and coloured violet → magenta → coral → orange → gold. Each has a 1pt white crest, and the field is drawn twice: blurred 26–34pt for heat, then crisp on top.

The ribbon has two scales and a strict budget. The **field** appears once per screen: the hero card on Home, the week chart on Stats, the full-bleed stage on Now Playing. The **strand** (three bands in 12–26pt) is the system's only decorative line: it divides sections, shows progress and measures share. Nothing else is gradient-filled except the amber primary button.

**Key Characteristics:**
- Warm-black canvas `#0C0807` with one 22% radial glow from the top edge
- Ribbon field: 6–7 bands, violet → gold, 1pt white crest, blurred twin beneath, canvas scrim under type
- Amber primary action (gold `#FFC56B` → orange `#FF7A1A`), orange glow, warm-black label
- Gold is the "live" colour: selected chip and tab, playing title, device name, deltas
- Floating bottom stack: coral-washed mini player above a glass tab capsule, on a solid canvas floor

## 2. Color Palette & Roles

### Stage & surfaces
- **Canvas** `#0C0807`: the only background; also the label colour on amber and gold fills.
- **Surface** `#1B1311`: cards, tiles, inactive chips, circular icon buttons.
- **Surface Hi** `#2A1C18`: mini player base, under a coral 42% → violet 14% wash.
- **Hairline** white 6–10%, 1pt: heroes 10%, capsules 8%, tiles 6%.
- **Glass** white 12% with a 14% stroke, or `ultraThinMaterial`: controls sitting on ribbons.

### Text
- **Text** `#FFF3EA`: headlines, row titles, glyphs. On ribbons, body copy drops to 72–74%.
- **Secondary** `#B39A8E`: metadata, "See all", unselected tabs, timestamps.

### Ember spectrum & accent discipline
- **Violet** `#7A3BFF` → **Magenta** `#E0348F` → **Coral** `#FF4D5E` → **Orange** `#FF7A1A` → **Gold** `#FFC56B`, always in this order. Violet and magenta must be present in every ribbon; they separate this from ordinary warm-dark themes.
- **Gold** means state: selected, playing, live device, positive delta, chart peak.
- **Orange** means energy: waveform glyph, notification dot, saved-offline glyph, button glow.
- **Coral** means affection: the liked heart and the mini-player wash.

## 3. Typography & Hierarchy

| Role | Font | Size | Weight | Tracking | Use |
|---|---|---|---|---|---|
| Figure | SF Pro Rounded | 56pt | 800 | −1.6 | The one big stat numeral; unit 18pt 700 |
| Display | SF Pro Rounded | 38pt | 800 | −0.8 | Hero title on the ribbon field |
| Title | SF Pro Rounded | 26pt | 800 | −0.5 | Screen title, playing track |
| Section | SF Pro Rounded | 21pt | 800 | 0 | Section heads |
| Button | SF Pro Rounded | 16pt | 700 | 0 | Amber pill label |
| Row Title | SF Pro Rounded | 15.5pt | 700 | 0 | Library rows, tiles, mini player |
| Meta | SF Pro Rounded | 12–13.5pt | 500–600 | 0 | Subtitles, counts, timestamps |
| Eyebrow | SF Pro Rounded | 10.5–11pt | 700 | +1.4 | All-caps labels |

Principles: one rounded family; 800 for anything named, 500–600 for anything described. All-caps only in eyebrows. Times and percentages use `.monospacedDigit()`.

## 4. Component & Surface Craft

- **Ribbon field**: `Canvas`, 72 samples per band. Each band is a sine centre line with a slower sine modulating its thickness. Two-stop gradient fill, 1pt 28%-white crest, blurred copy beneath, canvas scrim (0 → 62 → 97%) over the lower two thirds.
- **Ribbon strand**: three bands on the mid-line, amplitude 24% of height, one wave per ~130pt, colour left to right. The mono version (11% white) is the track.
- **Hero card**: 336pt tall, 34pt radius, 18pt padding. Glass eyebrow and 34pt glass ellipsis on top; display title, meta line and action row (46pt amber pill, two 46pt glass icons, overlapped 26pt listener dots) at the bottom.
- **Amber pill / play disc**: gold → orange diagonal, warm-black glyph, shadow `orange 55% / r16 / y6`; a 76pt disc on Now Playing.
- **Library row**: 54pt art (14pt radius; artists are circles), title, meta prefixed by a gold pin or orange saved glyph, trailing ellipsis. No separators; 12pt of air divides rows.
- **Ribbon section header**: title, a 12pt strand fading out to the right, then the sort or "See all" label.
- **Mini player**: 20pt radius, coral → violet wash, gold subtitle naming the output device, 2.5pt gold progress line.
- **Tab capsule**: `ultraThinMaterial` capsule, four tabs, selected in gold. The bottom stack sits on a solid canvas floor with a 26pt fade so content never shows through.

## 5. Layout, Spacing & Rhythm

- Screen margin 16pt (20pt on Now Playing); content starts 6pt below the safe area.
- Header → 14–16pt → chips → 16pt → hero. Sections: 24pt above the title, 12pt below.
- Now Playing stacks from the bottom up: up-next sheet, device row, transport, strand scrubber, title block, lyric pair. The ribbon stage owns the top 560pt, behind the status bar.

## 6. Data, Media & Interactive States

- **Week chart**: sits in the bottom 150pt of a 296pt, 34pt-radius stat card, so the peak label clears the delta line and the next section header never half-peeks above the mini player. Seven cosine-smoothed daily values drawn as three stacked crests (100%, 68%, 38%) in violet → magenta, magenta → orange and orange → gold. The peak day gets a 9pt gold dot ringed in canvas, a dashed stem, a bold label and a gold weekday letter.
- **Strand progress**: coloured strand masked to the progress width over the mono track. The 26pt scrubber adds a 14pt cream knob with an orange glow; 14pt meters have none.
- **States**: selected = gold; playing = gold title + orange waveform; liked = coral heart in glass; active toggle = gold glyph with a 4pt dot; inactive = Secondary. Pressed scales to 0.97. Deltas are gold with an up-right arrow; there is no red or green.

## 7. Do's & Don'ts

**Do**
- Keep violet and magenta in every ribbon.
- Draw every field twice (blurred, then crisp) and keep type on the canvas scrim.
- Use the strand wherever a line, bar or track is needed.
- Let gold mean "live or selected" and nothing else.

**Don't**
- Don't place more than one ribbon field on a screen, or tint card backgrounds with ribbon gradients.
- Don't use neutral greys or pure black; every dark has red-brown in it.
- Don't introduce green, red or blue for status.
- Don't use system `List`, grouped forms, navigation bars or row separators.
