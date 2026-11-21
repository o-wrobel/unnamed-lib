const std = @import("std");
const wgpu = @import("wgpu");

pub const Texture = @This();
raw: wgpu.Texture,

pub const Format = wgpu.Texture.Format;
pub const Dimension = enum(u32) {
    @"1d" = 1,
    @"2d",
    @"3d",
};
pub const Options = struct {
    width: u32,
    height: u32,
    dimension: Dimension,
    format: Format,
    mip_count: u32 = 0,
    sample_count: u32 = 1,
};

pub fn init(options: Options, usage: wgpu.Texture.Usage, device: wgpu.Device) Texture {
    return device.createTexture(.{
        .size = .{
            .width = options.width,
            .height = options.height,
        },
        .dimension = options.dimension,
        .format = @backingInt(options.format),
        .mip_level_count = options.mip_count,
        .sample_count = options.sample_count,
        .usage = usage,
    });
}

pub fn width(texture: *const Texture) Format {
    return wgpu.c.wgpuTextureGetWidth(texture.raw);
}
pub fn height(texture: *const Texture) Format {
    return wgpu.c.wgpuTextureGetHeight(texture.raw);
}
pub fn dimension(texture: *const Texture) Dimension {
    const raw = wgpu.c.wgpuTextureGetFormat(texture.raw);
    return @fromBackingInt(@intCast(raw));
}
pub fn format(texture: *const Texture) Format {
    const raw = wgpu.c.wgpuTextureGetFormat(texture.raw);
    return @fromBackingInt(@intCast(raw));
}
pub fn mipCount(texture: *const Texture) u32 {
    return wgpu.c.wgpuTextureGetMipLevelCount(texture.raw);
}
pub fn sampleCount(texture: *const Texture) u32 {
    return wgpu.c.wgpuTextureGetSampleCount(texture.raw);
}
