//! Links the unmodified tinyasr engine into one dynamic library, so that its C API can be called through `dart:ffi`.

// Without this line the linker drops the engine: nothing in this crate calls it.
pub use tinyasr::*;
