const std = @import("std");
const Allocator = std.mem.Allocator;

const glfw = @import("glfw");
pub const Window = glfw.Window;
const obj = @import("tinyobj");
const stbi = @import("stbi");
const wgpu = @import("wgpu");
pub const TextureHandle = wgpu.Texture;
pub const TextureViewHandle = wgpu.TextureView;
pub const Texture = struct {
    texture: Core.TextureHandle,
    view: Core.TextureViewHandle,
};

const math = @import("math");
const normalize = math.normalize;
const dot = math.dot;
const cross = math.cross;
const Rotation = math.Rotation;
const Mat4x4 = math.Mat4x4;
const modelTransform = math.modelTransform;
const projectionTransform = math.projectionTransform;
const Vec3f = math.Vec3f;

const types = @import("types");
const BindGroup = types.BindGroup;
const Color = types.Color;
const Image = types.Image;
const TextureAndView = types.TextureAndView;

const default = @import("defaults");
const Uniform = default.Uniform;
const uniform_stride = Uniform.stride();
const LightingUniform = default.LightingUniform;
const Vertex = default.Vertex;

const log = std.log.scoped(.UnnamedLib);

pub const Camera = @import("Camera.zig");

pub const SceneOptions = struct {
    pub const Model = struct {
        scale: f32 = 1,
        translation: Vec3f = @splat(0),
        rotation_along_origin: Rotation = .{},
    };
    pub const Projection = struct {
        /// In radians
        vertical_field_of_view: f32,
    };
    pub const Lighting = struct {
        directions: [2]Vec3f = .{ .{ 1.0, -0.9, 0.1 }, .{ 0.2, 0.4, 0.3 } },
        colors: [2]Vec3f = .{ .{ 1, 0.9, 0.8 }, .{ 1, 0.4, 0.1 } },
        hardness: f32 = 2,
        diffuse_strength: f32 = 1,
        specular_strength: f32 = 0.5,
    };
    model_transform: Model,
    projection_transform: Projection,
    camera: Camera,
    lighting: Lighting = .{},
};

pub const InitOptions = struct {
    window_width: u32,
    window_height: u32,
};

const background_color: Color = .{ 0.1, 0.1, 0.1 };

pub const Mesh = struct {
    vertices: []Vertex,
    buffer: wgpu.Buffer,

    pub fn init(data: []const u8, device: wgpu.Device, queue: wgpu.Queue, allocator: Allocator) !Mesh {
        const vertices = try loadOBJ(data, allocator);
        const vertex_buffer = try device.createBuffer(.{
            .size = vertices.len * @sizeOf(Vertex),
            .usage = .{ .copy_dst = true, .vertex = true },
        });
        queue.writeBuffer(Vertex, vertex_buffer, 0, vertices);
        return .{
            .buffer = vertex_buffer,
            .vertices = vertices,
        };
    }

    pub fn deinit(mesh: Mesh, allocator: Allocator) void {
        mesh.buffer.deinit();
        allocator.free(mesh.vertices);
    }
};

pub const Pipeline = struct {
    bind_group: wgpu.BindGroup,
    bind_group_layout: wgpu.BindGroupLayout,
    render_pipeline: wgpu.RenderPipeline,

    depth_texture: wgpu.Texture,
    depth_texture_view: wgpu.TextureView,

    uniform_buffer: wgpu.Buffer,
    lighting_uniform_buffer: wgpu.Buffer,

    mesh: Mesh,
    texture: wgpu.Texture,
    normal_texture: wgpu.Texture,
};

pub const Core = @This();
allocator: Allocator,
window: *Window,
device: wgpu.Device,
queue: wgpu.Queue,
surface: wgpu.Surface,
surface_format: wgpu.Texture.Format,

pipeline: ?Pipeline,

pub fn init(options: InitOptions, allocator: Allocator) !*Core {
    defer log.info("Initialization finished", .{});

    const core = try allocator.create(Core);
    errdefer allocator.destroy(core);

    try stbi.init(allocator);

    const instance = try wgpu.Instance.init(null);
    defer instance.deinit();

    const adapter = try instance.requestAdapterSync(.{});
    defer adapter.deinit();

    const device = try adapter.requestDeviceSync(.{
        .label = "My devicpipeline.?.e",
        .uncaptured_error_callback = onUncapturedError,
    });

    log.info("Initializing GLFW", .{});
    try glfw.init();
    glfw.windowHint(.client_api, .no_api);
    glfw.windowHint(.resizable, true);
    const window: *Window = try .create(
        @intCast(options.window_width),
        @intCast(options.window_height),
        "Hello, GLFW!",
        null,
        null,
    );
    log.info("Window created", .{});

    const queue = try device.getQueue();

    var surface = try createSurface(instance, window);
    const surface_capabilities = try surface.getCapabilities(adapter.adapter);
    const surface_format = surface_capabilities.formats[0];
    const window_size = window.getFramebufferSize();
    surface.configure(.{
        .width = @intCast(window_size[0]),
        .height = @intCast(window_size[1]),
        .format = surface_format,
        .usage = .{ .render_attachment = true }, // The surface is a target for a render pass
        .device = device,
    });

    core.* = .{
        .allocator = allocator,
        .window = window,
        .device = device,
        .queue = queue,
        .surface = surface,
        .surface_format = surface_format,
        .pipeline = null,
    };

    // Hand the heap-allocated Device to GLFW so callbacks can reach it.
    window.setUserPointer(core);
    _ = window.setFramebufferSizeCallback(&onWindowResizeCallback);

    const framebuffer_w: u32 = @intCast(window_size[0]);
    const framebuffer_h: u32 = @intCast(window_size[1]);
    if (framebuffer_w != options.window_width or framebuffer_h != options.window_height)
        resizeWindow(core, framebuffer_w, framebuffer_h);

    return core;
}

pub const BuildPipelineOptions = struct {
    model_filename: []const u8,
    texture: Texture,

    bind_group_layout: types.BindGroupLayout,
};

pub fn buildPipeline(core: *Core, options: BuildPipelineOptions, io: std.Io) !void {
    const device = core.device;
    const queue = core.queue;
    const allocator = core.allocator;

    // Uniforms
    const uniform_buffer = try device.createBuffer(.{
        .size = 2 * uniform_stride,
        .usage = .{ .copy_dst = true, .uniform = true },
    });

    const lighting_uniform_buffer = init: {
        const lighting_uniform_buffer = try device.createBuffer(.{
            .size = 2 * uniform_stride,
            .usage = .{ .copy_dst = true, .uniform = true },
        });
        break :init lighting_uniform_buffer;
    };

    // Shader
    const shader_module: wgpu.ShaderModule = try .init(device.device, .{ .wgsl = default.shader });
    log.info("Default shader loaded", .{});

    // Mesh
    const file = try std.Io.Dir.cwd().openFile(io, options.model_filename, .{});
    const file_length = try file.length(io);
    var reader_buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &reader_buffer);
    const vertex_file_data = try allocator.alloc(u8, file_length);
    defer allocator.free(vertex_file_data);
    try reader.interface.readSliceAll(vertex_file_data);

    const mesh: Mesh = try .init(vertex_file_data, device, queue, allocator);
    // Textures
    const mip_level_count: u32 = 6;

    const normal_texture_filename = "normals.jpg";
    const normal_texture, const normal_texture_view = try loadTextureFromFile("normals.jpg", mip_level_count, device, allocator);
    log.info("Normal map loaded: \x1B[34m{s}\x1B[0m", .{normal_texture_filename});

    // Depth texture
    const window_size = core.window.getFramebufferSize();
    const depth_texture, const depth_texture_view = try initDepthTexture(
        @intCast(window_size[0]),
        @intCast(window_size[1]),
        device,
    );

    const sampler = try device.createSampler(.{
        .label = "My sampler",

        // Address modes specify how the texture is
        // supposed to be displayed out of its bounds
        .address_mode_u = .clamp_to_edge,
        .address_mode_v = .clamp_to_edge,
        .address_mode_w = .clamp_to_edge,

        .mag_filter = .linear,
        .min_filter = .linear,
        .mipmap_filter = .linear,
        .lod_min_clamp = 0,
        .lod_max_clamp = mip_level_count,
        .compare = .undefined,
        .max_anisotropy = 1,
    });

    // Binding
    const bind_group_layout = try options.bind_group_layout.toApi(core.device, core.allocator);

    const bind_thing: BindGroup = .{
        .entries = &.{
            .{
                .resource = .{ .buffer = .{
                    .buffer = uniform_buffer,
                    .size = @sizeOf(Uniform),
                } },
            },
            .{ .resource = .{ .texture = options.texture.view } },
            .{ .resource = .{ .texture = normal_texture_view } },
            .{ .resource = .{ .sampler = sampler } },
            .{
                .resource = .{ .buffer = .{
                    .buffer = lighting_uniform_buffer,
                    .size = @sizeOf(LightingUniform),
                } },
            },
        },
        .label = "Bind group",
    };
    const bind_group = try bind_thing.toApi(bind_group_layout, device, allocator);
    log.info("Bind group created", .{});

    // Render pipeline
    const color_target: wgpu.RenderPipeline.ColorTargetState = .{
        .format = core.surface_format,
        .blend = .{},
        .write_mask = .all,
    };
    const render_pipeline = try createRenderPipeline(color_target, shader_module, bind_group_layout, device);
    log.info("Render pipeline created", .{});

    core.pipeline = .{
        .render_pipeline = render_pipeline,

        .bind_group = bind_group,
        .bind_group_layout = bind_group_layout,

        .depth_texture = depth_texture,
        .depth_texture_view = depth_texture_view,

        .texture = options.texture.texture,
        .normal_texture = normal_texture,
        .mesh = mesh,

        .uniform_buffer = uniform_buffer,
        .lighting_uniform_buffer = lighting_uniform_buffer,
    };
}

pub fn deinit(self: *Core) void {
    self.device.deinit();
    self.queue.deinit();
    self.surface.deinit();
    self.window.destroy();
    self.pipeline.?.bind_group.deinit();
    self.pipeline.?.bind_group_layout.deinit();
    self.pipeline.?.render_pipeline.deinit();

    self.pipeline.?.mesh.deinit(self.allocator);
    self.pipeline.?.uniform_buffer.deinit();

    self.pipeline.?.texture.deinit();
    self.pipeline.?.depth_texture.deinit();
    self.pipeline.?.depth_texture_view.deinit();

    stbi.deinit();
    self.allocator.destroy(self);
}

pub fn tick(core: *Core, scene_options: SceneOptions, ui_draw: ?UiDraw) !void {
    glfw.pollEvents();

    if (core.pipeline) |pipeline| {
        // The resize callback fires during pollEvents and updates
        // core.width/height, so the aspect ratio is fresh every frame.
        const window_width_f: f32 = @floatFromInt(core.window.getSize()[0]);
        const window_height_f: f32 = @floatFromInt(core.window.getSize()[1]);
        const aspect_ratio = window_width_f / window_height_f;
        const projection_transform = projectionTransform(
            aspect_ratio,
            scene_options.projection_transform.vertical_field_of_view,
        );
        const uniform: Uniform = .{
            .model_tranform = modelTransform(
                scene_options.model_transform.scale,
                scene_options.model_transform.translation,
                scene_options.model_transform.rotation_along_origin,
            ),
            .view_transform = scene_options.camera.viewTransform(),
            .camera_world_position = scene_options.camera.position(),
            .projection_transform = projection_transform,
        };
        core.queue.writeBuffer(Uniform, pipeline.uniform_buffer, 0, &.{uniform});

        const lighting_uniform: LightingUniform = .{
            .directions = .{
                vec4(scene_options.lighting.directions[0], 0),
                vec4(scene_options.lighting.directions[1], 0),
            },
            .colors = .{
                vec4(scene_options.lighting.colors[0], 1),
                vec4(scene_options.lighting.colors[1], 1),
            },
            .hardness = scene_options.lighting.hardness,
            .diffuse_strength = scene_options.lighting.diffuse_strength,
            .specular_strength = scene_options.lighting.specular_strength,
        };
        core.queue.writeBuffer(
            LightingUniform,
            pipeline.lighting_uniform_buffer,
            0,
            &.{lighting_uniform},
        );

        const target = try getNextSurfaceTextureView(core.surface) orelse return;
        const encoder = try core.device.createCommandEncoder(.{ .label = "My command encoder" });
        defer encoder.deinit();

        const color_attachment: wgpu.RenderPassEncoder.ColorAttachment = .{
            .view = target.view,
            .clear_value = color(background_color),
            .load_op = .clear,
            .store_op = .store,
        };

        const render_pass = try encoder.beginRenderPass(.{
            .color_attachments = &.{color_attachment},
            .label = "My render pass",
            .depth_stencil_attachment = .{
                .view = pipeline.depth_texture_view,
                .depth_clear_value = 1,
                .depth_load_op = .clear,
                .depth_store_op = .store,
                .depth_read_only = false,
            },
        });

        render_pass.setPipeline(pipeline.render_pipeline);

        const vertex_buffer = pipeline.mesh.buffer;

        render_pass.setVertexBuffer(0, vertex_buffer, 0, vertex_buffer.size);

        render_pass.setBindGroup(0, pipeline.bind_group, &.{0});
        const vertex_count: u32 = @intCast(vertex_buffer.size / @sizeOf(Vertex));
        render_pass.draw(vertex_count, 1, 0, 0);

        // Let the caller draw its UI inside this pass. Pass the actual target size:
        // after a resize the window may report a size that does not match the
        // surface texture we are rendering into yet.
        if (ui_draw) |ui| ui.draw(ui.context, render_pass.encoder, target.width, target.height);

        render_pass.end();
        render_pass.deinit();

        const command = try encoder.finish(.{ .label = "Command buffer" });

        core.queue.submitCommands(&.{command});

        try core.surface.present();

        target.view.deinit();
        _ = core.device.poll(false);
    } else {
        log.err("Build pipeline not built. Build one by calling \"context\".core.buildPipeline", .{});
        unreachable;
    }
}

fn createRenderPipeline(
    color_target: wgpu.RenderPipeline.ColorTargetState,
    shader: wgpu.ShaderModule,
    bind_group_layout: wgpu.BindGroupLayout,
    device: wgpu.Device,
) !wgpu.RenderPipeline {
    const layout = try device.createPipelineLayout("My pipeline layout", &.{bind_group_layout}, 0);

    return try device.createRenderPipeline(.{
        .label = "My render pipeline",
        .primitive = .{
            .topology = .triangle_list,
            .strip_index_format = .undefined,
            .front_face = .ccw,
            .cull_mode = .none,
        },
        .vertex = .{
            .module = shader,
            .entry_point = "vs_main",
            .buffers = &.{Vertex.buffer_layout},
        },
        .fragment = .{
            .module = shader,
            .entry_point = "fs_main",
            .targets = &.{color_target}, // Only one target for only one output color attachment
        },
        .layout = layout,
        .depth_stencil = .{
            .depth_compare = .less,
            .depth_write_enabled = true,
            .format = .depth24_plus,
            .stencil_read_mask = 0,
            .stencil_write_mask = 0,
        },
    });
}

fn createSurface(instance: wgpu.Instance, window: *Window) !wgpu.Surface {
    var source = wgpu.c.WGPUSurfaceSourceWaylandSurface{
        .chain = .{
            .next = null,
            .sType = wgpu.c.WGPUSType_SurfaceSourceWaylandSurface,
        },
        .display = glfw.getWaylandDisplay() orelse @panic("No Wayland display"),
        .surface = glfw.getWaylandWindow(window) orelse @panic("No Wayland surface"),
    };

    const surface_desc = wgpu.c.WGPUSurfaceDescriptor{
        .nextInChain = @ptrCast(&source.chain),
        .label = .{ .data = "Surface", .length = "Surface".len },
    };

    return try instance.createSurface(&surface_desc);
}

fn initDepthTexture(surface_width: u32, surface_height: u32, device: wgpu.Device) !TextureAndView {
    const depth_texture = try device.createTexture(.{
        .usage = .{ .render_attachment = true },
        .dimension = .@"2d",
        .format = .depth24_plus,
        .size = .{
            .width = surface_width,
            .height = surface_height,
        },
    });
    const depth_texture_view = try depth_texture.createView(.{
        .aspect = .depth_only,
        .dimension = .@"2d",
        .format = .depth24_plus,
    });
    return .{ depth_texture, depth_texture_view };
}

fn resizeWindow(core: *Core, new_width: u32, new_height: u32) void {
    core.surface.configure(.{
        .device = core.device,
        .width = new_width,
        .height = new_height,
        .format = core.surface_format,
        .usage = .{ .render_attachment = true },
    });

    core.pipeline.?.depth_texture.deinit();
    core.pipeline.?.depth_texture_view.deinit();
    const new_depth = initDepthTexture(new_width, new_height, core.device) catch |err| {
        log.err("resize: failed to recreate depth texture: {s}", .{@errorName(err)});
        return;
    };
    core.pipeline.?.depth_texture = new_depth.@"0";
    core.pipeline.?.depth_texture_view = new_depth.@"1";
}

fn onWindowResizeCallback(window: *Window, width: c_int, height: c_int) callconv(.c) void {
    const self: *Core = window.getUserPointer(Core) orelse return;
    if (width <= 0 or height <= 0) return; // window minimized
    self.resizeWindow(@intCast(width), @intCast(height));
}

pub fn loadTextureFromFile(filename: []const u8, mip_level_count: u32, device: wgpu.Device, allocator: Allocator) !TextureAndView {
    const channels = 4;
    const filename_sentinel = try allocator.dupeSentinel(u8, filename, 0);
    defer allocator.free(filename_sentinel);
    var loaded_image = try stbi.Image.loadFromFile(filename_sentinel, channels);
    defer loaded_image.deinit();

    const texture_desc: wgpu.Texture.Descriptor = .{
        .dimension = .@"2d",
        .format = .rgba8_unorm,
        .mip_level_count = mip_level_count,
        .sample_count = 1,
        .size = .{ .width = loaded_image.width, .height = loaded_image.height },
        .usage = .{ .texture_binding = true, .copy_dst = true },
    };
    const texture = try device.createTexture(texture_desc);

    // Create and upload texture data, one mip level at a time. Each mip level
    // is generated by downsampling the previous one, which is what
    // `createMipMap` expects (the source is exactly 2x the destination size).
    const image: Image = .{
        .pixels = @ptrCast(loaded_image.data),
        .width = loaded_image.width,
        .height = loaded_image.height,
    };
    var previous_image = image;
    for (0..mip_level_count) |level| {
        const destination: wgpu.Queue.TexelCopyTextureInfo = .{
            .texture = texture,
            .aspect = .all,
            .mip_level = @intCast(level),
        };
        const mip_level_size: wgpu.types.Extent3D = .{
            .width = texture.getWidth() / std.math.pow(u32, 2, @intCast(level)),
            .height = texture.getHeight() / std.math.pow(u32, 2, @intCast(level)),
        };
        const source: wgpu.types.TexelCopyBufferLayout = .{
            .bytes_per_row = 4 * mip_level_size.width,
            .rows_per_image = mip_level_size.height,
        };
        const image_to_upload = if (level == 0) image else try createMipMap(previous_image, allocator);

        const queue = try device.getQueue();

        queue.writeTexture(
            [4]u8,
            destination,
            image_to_upload.pixels,
            source,
            mip_level_size,
        );

        if (level != 0) {
            if (level != 1) previous_image.deinit(allocator);
            previous_image = image_to_upload;
        }
    }
    if (mip_level_count > 1) previous_image.deinit(allocator);

    const texture_view = try texture.createView(.{
        .aspect = .all,
        .dimension = .@"2d",
        .format = texture.getFormat(),
        .mip_level_count = texture_desc.mip_level_count,
    });

    return .{ texture, texture_view };
}

/// OBJ files are Y-up; our world is Z-up.
fn objToWorld(ptr: [*c]f32, i: usize) Vec3f {
    return .{ ptr[3 * i + 0], -ptr[3 * i + 2], ptr[3 * i + 1] };
}

pub fn loadOBJ(data: []const u8, allocator: Allocator) ![]Vertex {
    const scene = try obj.loadFromMemory(data, .{});
    const shape = (scene.shapes orelse unreachable)[0];
    const vertices = try allocator.alloc(Vertex, @intCast(shape.mesh.num_indices));

    for (0..shape.mesh.num_indices) |i| {
        const index = shape.mesh.indices[i];
        const vi: usize = @intCast(index.vertex_index);
        const ni: usize = @intCast(index.normal_index);
        const ti: usize = @intCast(index.texcoord_index);

        vertices[i] = Vertex{
            .position = objToWorld(scene.attributes.vertices.ptr, vi),
            .tangent = @splat(0),
            .bitangent = @splat(0),
            .normal = objToWorld(scene.attributes.normals.ptr, ni),
            .color = if (scene.attributes.colors.count > 0) .{
                scene.attributes.colors.ptr[3 * vi + 0],
                scene.attributes.colors.ptr[3 * vi + 1],
                scene.attributes.colors.ptr[3 * vi + 2],
            } else .{ 1, 1, 1 },
            .uv = .{
                scene.attributes.texcoords.ptr[2 * ti + 0],
                1 - scene.attributes.texcoords.ptr[2 * ti + 1],
            },
        };
    }

    // Per triangle, compute tangent/bitangent per corner (normal stays the
    // smooth OBJ normal).
    var t: usize = 0;
    while (t + 2 < shape.mesh.num_indices) : (t += 3) {
        const corners = vertices[t .. t + 3];
        inline for (0..3) |k| {
            const tbn = computeTBN(corners, vertices[t + k].normal);
            vertices[t + k].tangent = tbn[0];
            vertices[t + k].bitangent = tbn[1];
        }
    }

    return vertices;
}

pub fn createMipMap(previous_image: Image, allocator: Allocator) !Image {
    const width = previous_image.width / 2;
    const height = previous_image.height / 2;
    const pixels = try allocator.alloc([4]u8, width * height);
    for (0..height) |j| {
        for (0..width) |i| {
            const p_00: @Vector(4, u32) = previous_image.pixels[previous_image.width * (2 * j) + (2 * i)];
            const p_01: @Vector(4, u32) = previous_image.pixels[previous_image.width * (2 * j) + (2 * i + 1)];
            const p_10: @Vector(4, u32) = previous_image.pixels[previous_image.width * (2 * j + 1) + (2 * i)];
            const p_11: @Vector(4, u32) = previous_image.pixels[previous_image.width * (2 * j + 1) + (2 * i + 1)];
            const avg: @Vector(4, u8) = @intCast((p_00 + p_01 + p_10 + p_11) / @as(@Vector(4, u32), @splat(4)));
            var rgba: [4]u8 = avg;
            rgba[3] = 255;
            pixels[j * width + i] = rgba;
        }
    }
    return .{ .pixels = pixels, .width = width, .height = height };
}

const SurfaceTarget = struct {
    view: wgpu.TextureView,
    width: u32,
    height: u32,
};

fn getNextSurfaceTextureView(surface: wgpu.Surface) !?SurfaceTarget {
    const result = surface.getCurrentTexture();

    const surface_texture = init: switch (result) {
        .success => {
            @branchHint(.likely);
            break :init result.success;
        },
        .suboptimal => {
            break :init result.suboptimal;
        },
        .timeout => {
            return null;
        },
        else => {
            @branchHint(.unlikely);
            std.debug.panic("Got surface texture result: {}", .{result});
        },
    };
    const view = try wgpu.TextureView.init(
        surface_texture.texture,
        wgpu.TextureView.Descriptor{
            .label = "Surface texture view",
            .format = surface_texture.getFormat(),
            .dimension = .@"2d",
            .aspect = .all,
        },
    );
    return .{
        .view = view,
        .width = surface_texture.getWidth(),
        .height = surface_texture.getHeight(),
    };
}

fn computeTBN(corners: []const Vertex, expected_normal: Vec3f) [3]Vec3f {
    const p0 = corners[0].position;
    const p1 = corners[1].position;
    const p2 = corners[2].position;

    const e1 = p1 - p0;
    const e2 = p2 - p0;

    const duv1 = corners[1].uv - corners[0].uv;
    const duv2 = corners[2].uv - corners[0].uv;

    const det = duv1[0] * duv2[1] - duv2[0] * duv1[1];
    if (det == 0) return .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, expected_normal };

    var tangent = normalize(e1 * @as(Vec3f, @splat(duv2[1])) - e2 * @as(Vec3f, @splat(duv1[1])));
    var bitangent = normalize(e2 * @as(Vec3f, @splat(duv1[0])) - e1 * @as(Vec3f, @splat(duv2[0])));
    var normal = normalize(cross(tangent, bitangent));

    // Match the vertex normal's orientation, then orthonormalize.
    if (dot(normal, expected_normal) < 0) {
        tangent = -tangent;
        bitangent = -bitangent;
        normal = -normal;
    }
    tangent = normalize(tangent - expected_normal * @as(Vec3f, @splat(dot(tangent, expected_normal))));
    bitangent = cross(expected_normal, tangent);

    return .{ tangent, bitangent, expected_normal };
}

/// Called by wgpu whenever an error reaches the queue/device without being
/// captured by an error scope. Logging it here turns the terse "pipeline is
/// invalid" submit-time panic into the actual validation message.
fn onUncapturedError(err_type: wgpu.c.WGPUErrorType, message: []const u8) void {
    const name: []const u8 = switch (err_type) {
        wgpu.c.WGPUErrorType_Validation => "Validation",
        wgpu.c.WGPUErrorType_OutOfMemory => "OutOfMemory",
        wgpu.c.WGPUErrorType_Internal => "Internal",
        wgpu.c.WGPUErrorType_Unknown => "Unknown",
        else => "NoError/Other",
    };
    log.err("wgpu {s} error: {s}", .{ name, message });
}

/// Optional per-frame hook: invoked inside the render pass, right before it
/// ends, so callers can draw UI (ImGui, debug overlays, ...) without the
/// engine depending on any GUI library. `pass` is the raw
/// WGPURenderPassEncoder, and `width`/`height` are the actual render-target
/// size for this frame (they can differ from the window size right after a
/// resize), so UI libraries must use them instead of re-querying the window.
pub const UiDraw = struct {
    context: ?*anyopaque = null,
    draw: *const fn (?*anyopaque, *anyopaque, u32, u32) void,
};

fn color(c: Color) wgpu.Color {
    return .{ .r = c[0], .g = c[1], .b = c[2], .a = 1 };
}

fn vec4(v: Vec3f, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}
