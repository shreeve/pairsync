# PairSync website

[GitHub Pages](https://shreeve.github.io/pairsync/) serves lowercase `docs/` from `main`. The technical notes and benchmarks live there too. Build only the site files.

Edit [the Rip page](app/routes/index.rip), [components](app/components/ui.rip), [styles](../docs/site/pairsync.css), and [HTML shell](../docs/index.html). Run `./website/build.sh` from the repository root to package the Rip modules and copy the Rip and Tailwind runtimes. Set `RIP` to your built Rip checkout if it is not next to this repository. Commit the sources and generated files together.

For a local preview, serve `docs/` with `python3 -m http.server 8000 --bind 127.0.0.1 --directory docs`. Verify the project URL after deployment, including direct section links, both themes, screenshot enlargement, and the Homebrew copy button.

The [screenshots](../docs/design/IMPLEMENTATION.md) and README use the same lossless WebP assets. Keep the captures paired by theme. Use synthetic data, check the changed and deleted counts against the native preview, and keep the original 2× aspect ratios. Match performance numbers to the [two-Mac report](../docs/whisk-benchmark.md).
