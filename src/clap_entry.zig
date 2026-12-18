//! Keep the CLAP entry point out of the VST3 binary.
pub export const clap_entry = @import("plugin.zig").clap_entry;

test {
    _ = @import("tests.zig");
    _ = @import("editor.zig");
}
