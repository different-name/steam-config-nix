pub mod binary;
pub mod text;

// steam's own files nest a handful of levels; this only stops a hostile file from exhausting the stack
pub const MAX_DEPTH: usize = 256;
