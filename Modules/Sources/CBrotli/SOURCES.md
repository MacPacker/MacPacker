# CBrotli Source Curation Manifest

Google's brotli 1.2.1: the Brotli engine, which reads and writes `.br` and the
stream around a `.tar.br`. The submodule tracks a release tag of
https://github.com/google/brotli, unmodified. MIT (`vendor/brotli/LICENSE`).

`brotliSources` in `Package.swift` lists what the `CBrotli` target compiles;
update both together.

- `vendor/brotli/c/common/*.c`, `vendor/brotli/c/dec/*.c`,
  `vendor/brotli/c/enc/*.c` -- every C file; not `enc/static_init_lazy.cc`,
  which only the lazy static-init build takes
