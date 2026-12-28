# Art styles (experiment)

The same world as the other experiments, drawn in six styles that can be
switched while walking: paper cutout, stained glass, woodblock print, ink
that paints itself, and two mixes: printed paper and ink woodblock. None of them filters a finished picture: rays find what
each spot of the world is, and each style draws land, water, walls and plants
its own way, with every mark placed in world space.

Passes: rays (distance, material, object, normal) -> paint (land, then trees,
grass and flowers as upright cut shapes) -> finish (outlines and cast shadows
along the edges of objects) -> UI.

- **Paper**: one sheet per height step, each throwing a shadow on the next.
- **Glass**: pieces lie on the surfaces and split into smaller ones, one whole
  piece at a time, as you come closer.
- **Woodblock**: three flat inks per material, carved lines, a dark key block.
- **Ink**: a map of where you have walked; colour spreads out from your path
  and climbs the trees.

- **Printed paper**: the paper cutout in the woodblock inks, with carved needle
  strokes and optional thin dark lines around things (`--lines 1`, or "Paper outlines" in
  Settings; off by default).
- **Ink woodblock**: the blank ink sketch, filling with bright woodblock colours
  that soak out about 50 m around your path; far mountains and the sky keep a tint.

## Run

    cargo run --release -- capture out --size 1700x765 --views 4,3,16 --style 0
    cargo run --release -- walk out 60 --line 4,-20,2.6,-34 --style 1

For the ink, `--walked 45` arrives on foot from 45 m back, and
`--explored 45` has first walked 45 m ahead and returned.

## Not verified here

Speed, heat and feel on a phone.

## Android

`.github/workflows/android-art-styles.yml` builds a separate app
(`com.unwrittenpath.artstyles`) on pushes to `experiment/art-styles`. The walked
map is kept in memory only: restarting the app gives a blank sketch again.
