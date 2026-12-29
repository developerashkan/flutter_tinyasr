# tinyasr

`tinyasr/` is a copy of https://github.com/dkaraush/tinyasr at commit `ded454fb883c967cbb970a866170ada4b7f85fc9`:
`src/`, `include/`, `Cargo.toml` and `LICENSE`. License: Apache-2.0.

Changes, each marked where it was made:

- `Cargo.toml`: without `include` and `readme`, because the files they name are not all here.
- `src/model.rs`, `usual_ends`: the full stop of Japanese, Cantonese, Armenian, Amharic, Burmese, Bengali, Assamese, Odia
  and Punjabi, which their model files do not name. Before, live recognition added a second one to each sentence ("。.").
