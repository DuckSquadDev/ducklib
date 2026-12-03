const std = @import("std");

const vk = @import("vulkan-zig");
const c = @import("glfw_c");
const constants = @import("constants.zig");
const Format = constants.Format;
const AccessFlags = constants.AccessFlags;
const PipelineStageFlags = constants.PipelineStageFlags;

const log = std.log.scoped(.vk);

pub const Rhi = struct {
    vk_instance: vk.Instance,
    vki: vk.InstanceWrapper,

    const max_devices = 8;

    extern fn vkGetInstanceProcAddr(instance: ?vk.Instance, p_name: [*:0]const u8) callconv(.c) vk.PfnVoidFunction;
    extern fn vkGetDeviceProcAddr(device: vk.Device, p_name: [*:0]const u8) callconv(.c) vk.PfnVoidFunction;

    comptime {
        const testType: vk.PfnGetInstanceProcAddr = vkGetInstanceProcAddr;
        _ = testType;
    }

    pub fn init() !Rhi {
        const validation_layers: [1][*:0]const u8 = .{"VK_LAYER_KHRONOS_validation"};
        const extensions = [_][*:0]const u8{
            vk.instance_extensions.khr_surface.name,
            vk.instance_extensions.khr_wayland_surface.name,
        };
        const base: vk.BaseWrapper = vk.BaseWrapper.load(vkGetInstanceProcAddr);
        const app_info: vk.ApplicationInfo = .{
            .api_version = vk.API_VERSION_1_4.toU32(),
            .p_application_name = "fixme",
            .application_version = vk.makeApiVersion(0, 1, 0, 0).toU32(),
            .p_engine_name = "fixme",
            .engine_version = vk.makeApiVersion(0, 1, 0, 0).toU32(),
        };
        const create_info: vk.InstanceCreateInfo = .{
            .p_application_info = &app_info,
            .enabled_extension_count = 2,
            .pp_enabled_extension_names = &extensions,
            .enabled_layer_count = 1,
            .pp_enabled_layer_names = &validation_layers,
        };
        const instance: vk.Instance = try base.createInstance(&create_info, null);
        const vki = vk.InstanceWrapper.load(instance, base.dispatch.vkGetInstanceProcAddr.?);
        return .{ .vk_instance = instance, .vki = vki };
    }

    pub fn enumerateAdapters(self: *Rhi, adapters_out: []Adapter) !u32 {
        var adapters: [max_devices]vk.PhysicalDevice = undefined;
        var adapter_count: u32 = max_devices;
        _ = try self.vki.enumeratePhysicalDevices(self.vk_instance, &adapter_count, &adapters);
        const convert_adapter_count = @min(adapter_count, adapters_out.len);
        for (adapters[0..convert_adapter_count], 0..) |physical_device, i| {
            var id_props = std.mem.zeroInit(vk.PhysicalDeviceIDProperties, .{});
            var adapter_props = std.mem.zeroInit(vk.PhysicalDeviceProperties2, .{ .p_next = &id_props });
            adapter_props.p_next = &id_props;
            self.vki.getPhysicalDeviceProperties2(physical_device, &adapter_props);
            adapters_out[i] = .{
                .device_name = adapter_props.properties.device_name[0..128].*,
                .device_id = adapter_props.properties.device_id,
                .vendor_id = adapter_props.properties.vendor_id,
                .device_luid = @bitCast(id_props.device_luid),
                .type = .fromVk(adapter_props.properties.device_type),
                .handle = physical_device,
            };
        }
        return convert_adapter_count;
    }

    pub fn createDevice(self: *Rhi, adapter: *Adapter) !Device {
        const queue_families = self.findQueueFamilies(adapter);
        const queue_prio: [1]f32 = .{0.0};
        const queue_infos: [1]vk.DeviceQueueCreateInfo = .{
            .{
                .queue_count = 1,
                .queue_family_index = queue_families.graphics,
                .p_queue_priorities = &queue_prio,
            },
        };

        var sync2_info: vk.PhysicalDeviceSynchronization2Features = .{
            .synchronization_2 = vk.Bool32.true,
        };
        var dynamic_rendering_info: vk.PhysicalDeviceDynamicRenderingFeatures = .{
            .p_next = &sync2_info,
            .dynamic_rendering = vk.Bool32.true,
        };
        var timeline_sem_info: vk.PhysicalDeviceTimelineSemaphoreFeatures = .{
            .p_next = &dynamic_rendering_info,
            .timeline_semaphore = vk.Bool32.true,
        };
        var physical_device_12_features_info: vk.PhysicalDeviceVulkan12Features = .{
            .p_next = &timeline_sem_info,
            .buffer_device_address = vk.Bool32.true,
        };

        const create_info: vk.DeviceCreateInfo = .{
            .p_next = &physical_device_12_features_info,
            .enabled_extension_count = 1,
            .pp_enabled_extension_names = &.{vk.device_extensions.khr_swapchain.name},
            .queue_create_info_count = 1,
            .p_queue_create_infos = &queue_infos,
            .enabled_layer_count = 0,
        };
        const vk_device = try self.vki.createDevice(adapter.handle, &create_info, null);
        const vkd: vk.DeviceWrapper = vk.DeviceWrapper.load(vk_device, vkGetDeviceProcAddr);
        const graphics_queue = vkd.getDeviceQueue(vk_device, queue_families.graphics, 0);
        return .{
            .vk_device = vk_device,
            .vk_physical_device = adapter.handle,
            .vkd = vkd,
            .vki = self.vki,
            .graphics_queue = .{ .vk_queue = graphics_queue, .vkd = vkd, .family_index = queue_families.graphics },
        };
    }

    fn findQueueFamilies(self: *Rhi, adapter: *Adapter) QueueFamilyIndices {
        const max_families = 8;
        var families: [max_families]vk.QueueFamilyProperties2 = @splat(.{ .queue_family_properties = undefined });
        var family_count: u32 = 0;
        var indices: QueueFamilyIndices = .{};
        self.vki.getPhysicalDeviceQueueFamilyProperties2(adapter.handle, &family_count, null);
        std.debug.assert(family_count <= max_families);
        self.vki.getPhysicalDeviceQueueFamilyProperties2(adapter.handle, &family_count, &families);
        for (families[0..family_count], 0..) |family, i| {
            if (family.queue_family_properties.queue_flags.graphics) {
                indices.graphics = @intCast(i);
            }
        }
        return indices;
    }
};

const QueueFamilyIndices = struct {
    graphics: u32 = std.math.maxInt(u32),
    compute: u32 = std.math.maxInt(u32),
    transfer: u32 = std.math.maxInt(u32),
};

pub const Adapter = struct {
    const Type = enum {
        discrete_gpu,
        integrated_gpu,
        cpu,
        other,

        pub fn fromVk(vk_type: vk.PhysicalDeviceType) Type {
            return switch (vk_type) {
                .discrete_gpu => .discrete_gpu,
                .integrated_gpu => .integrated_gpu,
                .cpu => .cpu,
                else => .other,
            };
        }
    };
    device_name: [128]u8,
    device_luid: u64,
    handle: vk.PhysicalDevice, // TODO: Remove and instead use a function to match the device luid (and maybe more) to find the right one
    device_id: u32,
    vendor_id: u32,
    type: Type,
};

pub const Device = struct {
    vk_device: vk.Device,
    vk_physical_device: vk.PhysicalDevice,
    vkd: vk.DeviceWrapper,
    vki: vk.InstanceWrapper,
    graphics_queue: CommandQueue,

    pub fn createCommandBuffer(self: *Device) !CommandBuffer {
        const pool_create_info: vk.CommandPoolCreateInfo = .{
            .queue_family_index = self.graphics_queue.family_index,
            .flags = .{ .reset_command_buffer = true },
        };
        const vk_pool = try self.vkd.createCommandPool(self.vk_device, &pool_create_info, null);
        const buffer_create_info: vk.CommandBufferAllocateInfo = .{
            .command_buffer_count = 1,
            .command_pool = vk_pool,
            .level = vk.CommandBufferLevel.primary,
        };
        var vk_buffer: [1]vk.CommandBuffer = undefined;
        try self.vkd.allocateCommandBuffers(self.vk_device, &buffer_create_info, &vk_buffer);
        return .{ .vk_pool = vk_pool, .vk_buffer = vk_buffer[0], .device = self };
    }

    pub fn createSemaphore(self: *Device, kind: SemaphoreKind, initial_value: u64) !Semaphore {
        const type_info: vk.SemaphoreTypeCreateInfo = .{
            .semaphore_type = kind.toVk(),
            .initial_value = initial_value,
        };
        const create_info: vk.SemaphoreCreateInfo = .{
            .p_next = &type_info,
        };
        const sem = try self.vkd.createSemaphore(self.vk_device, &create_info, null);
        return .{ .vk_semaphore = sem };
    }

    pub fn waitSemaphore(self: *Device, sem: *const Semaphore, value: u64) !void {
        const wait_info: vk.SemaphoreWaitInfo = .{
            .p_semaphores = &.{sem.vk_semaphore},
            .semaphore_count = 1,
            .p_values = &.{value},
        };
        _ = try self.vkd.waitSemaphores(self.vk_device, &wait_info, std.math.maxInt(u64));
    }

    pub fn createBuffer(self: *Device, size: u64, usage: BufferUsage) !Buffer {
        const usage_flags_2_ext: vk.BufferUsageFlags2CreateInfo = .{
            .usage = usage.toVk(),
        };
        const create_info: vk.BufferCreateInfo = .{
            .p_next = &usage_flags_2_ext,
            .size = size,
            .queue_family_index_count = 1,
            .p_queue_family_indices = &.{self.graphics_queue.family_index},
            .usage = .{},
            .sharing_mode = vk.SharingMode.exclusive,
            .flags = .{},
        };
        const vk_buffer = try self.vkd.createBuffer(self.vk_device, &create_info, null);

        const mem_req = self.vkd.getBufferMemoryRequirements(self.vk_device, vk_buffer);
        _ = mem_req;
        const mem_type_idx = self.findMemoryType();

        const alloc_info: vk.MemoryAllocateInfo = .{
            .allocation_size = size,
            .memory_type_index = mem_type_idx,
        };
        const memory = try self.vkd.allocateMemory(self.vk_device, &alloc_info, null);

        return .{
            .vk_buffer = vk_buffer,
            .vk_memory = memory,
            .gpu_addr = @backingInt(vk_buffer),
            .cpu_ptr = null,
            .size = size,
        };
    }

    fn findMemoryType(self: *Device) u32 {
        var mem_props: vk.PhysicalDeviceMemoryProperties2 = undefined;
        self.vki.getPhysicalDeviceMemoryProperties2(self.vk_physical_device, &mem_props);
        return mem_props.memory_properties.memory_types[0].heap_index;
    }

    pub fn destroyBuffer(self: *Device, buffer: *Buffer) void {
        if (buffer.vk_buffer != .null) {
            self.vkd.destroyBuffer(self.vk_device, buffer.vk_buffer, null);
            buffer.vk_buffer = .null;
        }

        if (buffer.vk_memory != .null) {
            self.vkd.freeMemory(self.vk_device, buffer.vk_memory, null);
            buffer.vk_memory = .null;
        }

        buffer.size = 0;
        buffer.gpu_addr = 0;
    }
};

pub const CommandQueue = struct {
    vk_queue: vk.Queue,
    vkd: vk.DeviceWrapper,
    family_index: u32,

    pub fn submit(self: *CommandQueue, list: *const CommandBuffer, wait_sem: *const Semaphore, signal_sems: []const SignalInfo) !void {
        var vk_signal_sems: [8]vk.SemaphoreSubmitInfo = undefined;
        for (signal_sems, 0..signal_sems.len) |sem, i| vk_signal_sems[i] = sem.toVk();

        const wait_info: vk.SemaphoreSubmitInfo = .{
            .value = 0,
            .device_index = 0,
            .semaphore = wait_sem.vk_semaphore,
            .stage_mask = .{ .color_attachment_output = true },
        };
        const buffer_info: vk.CommandBufferSubmitInfo = .{
            .device_mask = 1,
            .command_buffer = list.vk_buffer,
        };
        const submit_info: vk.SubmitInfo2 = .{
            .wait_semaphore_info_count = 1,
            .p_wait_semaphore_infos = &.{wait_info},
            .signal_semaphore_info_count = @intCast(signal_sems.len),
            .p_signal_semaphore_infos = &vk_signal_sems,
            .command_buffer_info_count = 1,
            .p_command_buffer_infos = &.{buffer_info},
        };
        try self.vkd.queueSubmit2(self.vk_queue, &.{submit_info}, .null);
    }
};

pub const CommandBuffer = struct {
    device: *Device,
    vk_pool: vk.CommandPool,
    vk_buffer: vk.CommandBuffer,

    pub fn open(self: *CommandBuffer) !void {
        const begin_info: vk.CommandBufferBeginInfo = .{ .flags = .{ .one_time_submit = true } };
        try self.device.vkd.beginCommandBuffer(self.vk_buffer, &begin_info);
    }

    pub fn close(self: *CommandBuffer) !void {
        try self.device.vkd.endCommandBuffer(self.vk_buffer);
    }

    pub fn reset(self: *CommandBuffer) !void {
        try self.device.vkd.resetCommandBuffer(self.vk_buffer, .{});
    }

    pub fn clearRt(self: *CommandBuffer, image: *Image, current_image_layout: ImageUsage, color_rgba: Color) void {
        const range: [1]vk.ImageSubresourceRange = .{image.fullSubresource().toVk()};
        self.device.vkd.cmdClearColorImage(self.vk_buffer, image.vk_image, current_image_layout.toVk(), &color_rgba.toVk(), &range);
    }

    pub fn transitionImage(self: *CommandBuffer, image: *Image, current_layout: ImageUsage, new_layout: ImageUsage) void {
        const old_flags: TransitionFlags = .image(current_layout, image.aspect_mask);
        const new_flags: TransitionFlags = .image(new_layout, image.aspect_mask);
        const barrier: vk.ImageMemoryBarrier2 = .{
            .src_access_mask = old_flags.access.toVk(),
            .src_stage_mask = old_flags.stage.toVk(),
            .dst_access_mask = new_flags.access.toVk(),
            .dst_stage_mask = new_flags.stage.toVk(),
            .old_layout = current_layout.toVk(),
            .new_layout = new_layout.toVk(),
            .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
            .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
            .image = image.vk_image,
            .subresource_range = image.fullSubresource().toVk(),
        };
        const dep_info: vk.DependencyInfo = .{
            .image_memory_barrier_count = 1,
            .p_image_memory_barriers = &.{barrier},
        };
        self.device.vkd.cmdPipelineBarrier2(self.vk_buffer, &dep_info);
    }
};

pub const Swapchain = struct {
    const max_image_count = 4;

    vk_swapchain: vk.SwapchainKHR,
    vk_surface: vk.SurfaceKHR,
    device: *Device,
    rhi: *Rhi,
    images: [max_image_count]Image,
    image_views: [max_image_count]ImageView,
    render_completed_sems: [max_image_count]Semaphore,
    current_frame_index: u64 = 0,
    current_image_index: u8 = 0,
    image_count: u8 = 0,
    width: u32 = 0,
    height: u32 = 0,
    format: Format,

    pub fn init(
        rhi: *Rhi,
        device: *Device,
        window_handle: *c.GLFWwindow,
        width: u32,
        height: u32,
        format: Format,
        image_count: u8,
    ) !Swapchain {
        std.debug.assert(image_count <= max_image_count);

        var raw_vk_surface: c.VkSurfaceKHR = undefined;
        _ = c.glfwCreateWindowSurface(@ptrCast(rhi.vk_instance), window_handle, null, &raw_vk_surface);
        const vk_surface: vk.SurfaceKHR = @fromBackingInt(@intCast(@intFromPtr(raw_vk_surface)));

        const create_info: vk.SwapchainCreateInfoKHR = .{
            .surface = vk_surface,
            .min_image_count = image_count,
            .image_extent = .{ .width = width, .height = height },
            .image_format = format.toVk(),
            .image_color_space = .srgb_nonlinear_khr,
            .image_array_layers = 1,
            .image_usage = .{ .color_attachment = true, .transfer_dst = true },
            .present_mode = .immediate_khr,
            .image_sharing_mode = .exclusive,
            .composite_alpha = .{ .opaque_khr = true },
            .pre_transform = .{ .identity_khr = true },
            .clipped = .true,
        };
        const vk_swapchain = try device.vkd.createSwapchainKHR(device.vk_device, &create_info, null);

        var sc_image_count: u32 = 0;
        _ = try device.vkd.getSwapchainImagesKHR(device.vk_device, vk_swapchain, &sc_image_count, null);
        std.debug.assert(sc_image_count == image_count);
        var vk_images: [max_image_count]vk.Image = undefined;
        _ = try device.vkd.getSwapchainImagesKHR(device.vk_device, vk_swapchain, &sc_image_count, &vk_images);
        var vk_image_views: [max_image_count]vk.ImageView = undefined;
        var temp_vk_sem: vk.Semaphore = undefined;
        var images: [max_image_count]Image = undefined;
        var image_views: [max_image_count]ImageView = undefined;
        var render_completed_sems: [max_image_count]Semaphore = undefined;
        const aspect_mask: ImageAspectFlags = .{ .color = true };

        for (vk_images[0..image_count], 0..) |vk_image, i| {
            const sem_create_info: vk.SemaphoreCreateInfo = .{};
            temp_vk_sem = try device.vkd.createSemaphore(device.vk_device, &sem_create_info, null);
            render_completed_sems[i] = .{ .vk_semaphore = temp_vk_sem };

            const view_create_info: vk.ImageViewCreateInfo = .{
                .format = format.toVk(),
                .image = vk_image,
                .view_type = vk.ImageViewType.@"2d",
                .components = .{
                    .r = vk.ComponentSwizzle.identity,
                    .g = vk.ComponentSwizzle.identity,
                    .b = vk.ComponentSwizzle.identity,
                    .a = vk.ComponentSwizzle.identity,
                },
                .subresource_range = .{
                    .aspect_mask = aspect_mask.toVk(),
                    .base_mip_level = 0,
                    .level_count = 1,
                    .base_array_layer = 0,
                    .layer_count = 1,
                },
            };
            vk_image_views[i] = try device.vkd.createImageView(device.vk_device, &view_create_info, null);
            image_views[i] = .{ .vk_image_view = vk_image_views[i] };
            images[i] = .{ .vk_image = vk_image, .aspect_mask = aspect_mask };
        }

        return .{
            .vk_swapchain = vk_swapchain,
            .vk_surface = vk_surface,
            .device = device,
            .rhi = rhi,
            .images = images,
            .image_views = image_views,
            .render_completed_sems = render_completed_sems,
            .image_count = image_count,
            .width = width,
            .height = height,
            .format = format,
        };
    }

    pub fn deinit(self: *Swapchain) void {
        self.rhi.vkd.destroySurfaceKHR(self.rhi.vk_instance, self.vk_surface, null);
        self.device.vkd.destroySwapchainKHR(self.device.vk_device, self.vk_swapchain, null);
        // TODO: Don't I need to destroy images, image views and semaphores?
    }

    pub fn cur_image(self: *Swapchain) *Image {
        return &self.images[self.current_image_index];
    }

    pub fn cur_render_complete_sem(self: *Swapchain) *Semaphore {
        return &self.render_completed_sems[self.current_image_index];
    }

    pub fn acquireNextImage(self: *Swapchain, wait_sem: *Semaphore) !void {
        self.current_frame_index += 1;
        const acquire_info: vk.AcquireNextImageInfoKHR = .{
            .swapchain = self.vk_swapchain,
            .timeout = std.math.maxInt(u64),
            .device_mask = 1,
            .semaphore = wait_sem.vk_semaphore,
        };
        const next_image = try self.device.vkd.acquireNextImage2KHR(self.device.vk_device, &acquire_info);
        self.current_image_index = @intCast(next_image.image_index);
    }

    pub fn present(self: *Swapchain) !void {
        var vk_result: [1]vk.Result = undefined;
        const present_info: vk.PresentInfoKHR = .{
            .swapchain_count = 1,
            .p_swapchains = @ptrCast(&self.vk_swapchain),
            .p_image_indices = &.{self.current_image_index},
            .wait_semaphore_count = 1,
            .p_wait_semaphores = &.{self.cur_render_complete_sem().vk_semaphore},
            .p_results = &vk_result,
        };
        _ = try self.device.vkd.queuePresentKHR(self.device.graphics_queue.vk_queue, &present_info);
    }
};

pub const SemaphoreKind = enum(u8) {
    binary = @backingInt(vk.SemaphoreType.binary),
    timeline = @backingInt(vk.SemaphoreType.timeline),

    pub fn toVk(self: SemaphoreKind) vk.SemaphoreType {
        return switch (self) {
            .binary => vk.SemaphoreType.binary,
            .timeline => vk.SemaphoreType.timeline,
        };
    }
};

pub const Buffer = struct {
    vk_buffer: vk.Buffer,
    vk_memory: vk.DeviceMemory,
    gpu_addr: vk.DeviceAddress,
    cpu_ptr: ?[*]u8,
    size: u64,
};

pub const Image = struct {
    vk_image: vk.Image,
    aspect_mask: ImageAspectFlags,

    pub fn fullSubresource(self: *Image) ImageSubresource {
        return .{ .aspect_mask = self.aspect_mask };
    }
};

pub const ImageView = struct {
    vk_image_view: vk.ImageView,
};

pub const ImageSubresource = struct {
    aspect_mask: ImageAspectFlags,
    base_mip: u32 = 0,
    mip_count: u32 = vk.REMAINING_MIP_LEVELS,
    base_layer: u32 = 0,
    layer_count: u32 = vk.REMAINING_ARRAY_LAYERS,

    pub fn toVk(self: ImageSubresource) vk.ImageSubresourceRange {
        return .{
            .aspect_mask = self.aspect_mask.toVk(),
            .base_array_layer = self.base_layer,
            .layer_count = self.layer_count,
            .base_mip_level = self.base_mip,
            .level_count = self.mip_count,
        };
    }
};

pub const ImageAspectFlags = packed struct(u32) {
    color: bool = false,
    depth: bool = false,
    stencil: bool = false,
    metadata: bool = false,
    _padding: u28 = 0,

    pub fn toVk(self: ImageAspectFlags) vk.ImageAspectFlags {
        return .{
            .color = self.color,
            .depth = self.depth,
            .stencil = self.stencil,
            .metadata = self.metadata,
        };
    }
};

pub const ImageUsage = enum(u32) {
    undefined = @backingInt(vk.ImageLayout.undefined),
    general = @backingInt(vk.ImageLayout.general),
    color_attachment = @backingInt(vk.ImageLayout.color_attachment_optimal),
    depth_stencil_attachment = @backingInt(vk.ImageLayout.depth_stencil_attachment_optimal),
    depth_stencil_read_only = @backingInt(vk.ImageLayout.depth_stencil_read_only_optimal),
    shader_read_only = @backingInt(vk.ImageLayout.shader_read_only_optimal),
    transfer_src = @backingInt(vk.ImageLayout.transfer_src_optimal),
    transfer_dst = @backingInt(vk.ImageLayout.transfer_dst_optimal),
    present_src = @backingInt(vk.ImageLayout.present_src_khr),

    pub fn toVk(self: ImageUsage) vk.ImageLayout {
        return @fromBackingInt(@intCast(@backingInt(self)));
    }
};

pub const TransitionFlags = struct {
    access: AccessFlags,
    stage: PipelineStageFlags,

    pub fn image(usage: ImageUsage, aspect: ImageAspectFlags) TransitionFlags {
        _ = aspect;
        return switch (usage) {
            .undefined => .{
                .access = .{},
                .stage = .{ .all_commands = true },
            },
            .color_attachment => .{
                .access = .{ .color_attachment_read = true, .color_attachment_write = true },
                .stage = .{ .color_attachment_output = true },
            },
            .transfer_dst => .{
                .access = .{ .transfer_write = true },
                .stage = .{ .all_transfer = true },
            },
            .present_src => .{
                .access = .{},
                .stage = .{},
            },
            else => unreachable,
        };
    }
};

pub const ShareMode = enum(u32) {
    exclusive = 0,
    concurrent = 1,
};

pub const BufferUsage = packed struct(u64) {
    transfer_src: bool = false,
    transfer_dst: bool = false,
    uniform_texel_buffer: bool = false,
    storage_texel_buffer: bool = false,
    uniform_buffer: bool = false,
    storage_buffer: bool = false,
    index_buffer: bool = false,
    vertex_buffer: bool = false,
    indirect_buffer: bool = false,
    conditional_rendering_ext: bool = false,
    shader_binding_table: bool = false,
    transform_feedback_buffer_ext: bool = false,
    transform_feedback_counter_buffer_ext: bool = false,
    video_decode_src: bool = false,
    video_decode_dst: bool = false,
    video_encode_dst: bool = false,
    video_encode_src: bool = false,
    shader_device_address: bool = false,
    _reserved_bit_18: bool = false,
    acceleration_structure_build_input_read_only: bool = false,
    acceleration_structure_storage: bool = false,
    sampler_descriptor_buffer_ext: bool = false,
    resource_descriptor_buffer_ext: bool = false,
    micromap_build_input_read_only_ext: bool = false,
    micromap_storage_ext: bool = false,
    execution_graph_scratch_amdx: bool = false,
    push_descriptors_descriptor_buffer_ext: bool = false,
    tile_memory_qcom: bool = false,
    descriptor_heap_ext: bool = false,
    data_graph_foreign_descriptor_arm: bool = false,
    _reserved_bit_30: bool = false,
    preprocess_buffer_ext: bool = false,
    memory_decompression_ext: bool = false,
    compressed_data_dgf1_amdx: bool = false,
    _reserved_bits_34_to_63: u30 = 0,
    pub fn toVk(self: BufferUsage) vk.BufferUsageFlags2 {
        return .{
            .transfer_src = self.transfer_src,
            .transfer_dst = self.transfer_dst,
            .uniform_texel_buffer = self.uniform_texel_buffer,
            .storage_texel_buffer = self.storage_texel_buffer,
            .uniform_buffer = self.uniform_buffer,
            .storage_buffer = self.storage_buffer,
            .index_buffer = self.index_buffer,
            .vertex_buffer = self.vertex_buffer,
            .indirect_buffer = self.indirect_buffer,
            .conditional_rendering_ext = self.conditional_rendering_ext,
            .shader_binding_table_khr = self.shader_binding_table,
            .transform_feedback_buffer_ext = self.transform_feedback_buffer_ext,
            .transform_feedback_counter_buffer_ext = self.transform_feedback_counter_buffer_ext,
            .video_decode_src_khr = self.video_decode_src,
            .video_decode_dst_khr = self.video_decode_dst,
            .video_encode_dst_khr = self.video_encode_dst,
            .video_encode_src_khr = self.video_encode_src,
            .shader_device_address = self.shader_device_address,
            ._reserved_bit_18 = self._reserved_bit_18,
            .acceleration_structure_build_input_read_only_khr = self.acceleration_structure_build_input_read_only,
            .acceleration_structure_storage_khr = self.acceleration_structure_storage,
            .sampler_descriptor_buffer_ext = self.sampler_descriptor_buffer_ext,
            .resource_descriptor_buffer_ext = self.resource_descriptor_buffer_ext,
            .micromap_build_input_read_only_ext = self.micromap_build_input_read_only_ext,
            .micromap_storage_ext = self.micromap_storage_ext,
            .execution_graph_scratch_amdx = self.execution_graph_scratch_amdx,
            .push_descriptors_descriptor_buffer_ext = self.push_descriptors_descriptor_buffer_ext,
            .tile_memory_qcom = self.tile_memory_qcom,
            .descriptor_heap_ext = self.descriptor_heap_ext,
            .data_graph_foreign_descriptor_arm = self.data_graph_foreign_descriptor_arm,
            ._reserved_bit_30 = self._reserved_bit_30,
            .preprocess_buffer_ext = self.preprocess_buffer_ext,
            .memory_decompression_ext = self.memory_decompression_ext,
            .compressed_data_dgf1_amdx = self.compressed_data_dgf1_amdx,
            ._reserved_bits_34_to_63 = self._reserved_bits_34_to_63,
        };
    }
};

pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,

    pub fn toVk(self: Color) vk.ClearColorValue {
        return .{ .float_32 = .{ self.r, self.g, self.b, self.a } };
    }
};

pub const SignalInfo = struct {
    semaphore: *Semaphore,
    signal_value: u64,
    stage_mask: PipelineStageFlags,

    pub fn toVk(self: *const SignalInfo) vk.SemaphoreSubmitInfo {
        return .{
            .value = self.signal_value,
            .device_index = 0,
            .semaphore = self.semaphore.vk_semaphore,
            .stage_mask = self.stage_mask.toVk(),
        };
    }
};

pub const Semaphore = struct {
    vk_semaphore: vk.Semaphore,
};
