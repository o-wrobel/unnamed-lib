const std = @import("std");
const wgpu = @import("wgpu");

pub const TextureHandle = wgpu.Texture;
pub const TextureViewHandle = wgpu.TextureView;

pub const Texture = @This();
texture: TextureHandle,
view: TextureViewHandle,

pub const Format = wgpu.Texture.Format;
pub const Dimension = enum(u32) {
    @"1d" = 1,
    @"2d",
    @"3d",
};

pub fn width(texture: *const Texture) Format {
    return wgpu.c.wgpuTextureGetWidth(texture.texture.raw);
}
pub fn height(texture: *const Texture) Format {
    return wgpu.c.wgpuTextureGetHeight(texture.texture.raw);
}
pub fn dimension(texture: *const Texture) Dimension {
    const raw = wgpu.c.wgpuTextureGetFormat(texture.texture.raw);
    return @fromBackingInt(@intCast(raw));
}
pub fn format(texture: *const Texture) Format {
    const raw = wgpu.c.wgpuTextureGetFormat(texture.texture.raw);
    return @fromBackingInt(@intCast(raw));
}
pub fn mipCount(texture: *const Texture) u32 {
    return wgpu.c.wgpuTextureGetMipLevelCount(texture.texture.raw);
}
pub fn sampleCount(texture: *const Texture) u32 {
    return wgpu.c.wgpuTextureGetSampleCount(texture.texture.raw);
}
