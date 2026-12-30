# Working on flutter_tinyasr

You need Flutter and [Rust](https://rustup.rs).

```bash
flutter test
```

The first run downloads about 45 MB of models to `.dart_tool/flutter_tinyasr/models`. Skip those tests with
`flutter test --exclude-tags models`.

## Updating tinyasr

1. Copy `src/`, `include/`, `Cargo.toml` and `LICENSE` over `third_party/tinyasr`, make the changes listed in
   `third_party/README.md` again if they are still needed, and update that file.
2. Compare `include/*.h` with `lib/src/bindings.dart`.
3. Build the engine and write the list of models from a checkout that contains `models/`:

   ```bash
   cargo build --release --manifest-path rust/Cargo.toml
   pip install babel
   python3 tool/generate_catalog.py ../tinyasr
   dart format lib
   ```

## Prebuilt engines

With prebuilt engines, apps build without Rust. For each version of the engine:

1. Push a tag such as `native-v0.1.0`. `.github/workflows/prebuilt.yml` compiles all targets and makes a release.
2. Pin the files of that release:

   ```bash
   dart run tool/pin_prebuilt.dart https://github.com/OWNER/REPO/releases/download/native-v0.1.0
   ```

3. Commit `lib/src/prebuilt.dart`, and remove the paragraph about Rust from the README the first time.

Apps can still compile the engine themselves by setting `build_from_source: true` under
`hooks: user_defines: flutter_tinyasr:` in their `pubspec.yaml`.
