const std = @import("std");

const render = @import("render");
const platform = @import("platform");

const log = std.log.scoped(.hello_triangle);

const FrameContext = struct {
    const max_in_flight_frames = 4;

    frame_count: u8,
    image_available_sems: [max_in_flight_frames]render.rhi.Semaphore,
    cmd_buffers: [max_in_flight_frames]render.rhi.CommandBuffer,
    frame_sem: render.rhi.Semaphore,

    pub fn init(device: *render.rhi.Device, in_flight_frame_count: u8) !FrameContext {
        var self: FrameContext = .{
            .frame_count = in_flight_frame_count,
            .image_available_sems = undefined,
            .cmd_buffers = undefined,
            .frame_sem = try device.createSemaphore(.timeline, 0),
        };
        for (0..in_flight_frame_count) |frame_i| {
            self.image_available_sems[frame_i] = try device.createSemaphore(.binary, 0);
            self.cmd_buffers[frame_i] = try device.createCommandBuffer();
        }
        return self;
    }

    pub fn deinit(self: *FrameContext, device: *render.rhi.Device) !void {
        _ = self;
        _ = device;
        // try device.destroySemaphore(self.frame_sem);
        // for (0..self.frame_count) |i| {
        //     try device.destroyCommandBuffer(self.cmd_buffers[i]);
        //     try device.destroySemaphore(self.image_available_sems[i]);
        // }
    }

    pub fn getBuffer(self: *FrameContext, i: u64) *render.rhi.CommandBuffer {
        return &self.cmd_buffers[i % self.frame_count];
    }

    pub fn getImageAvailableSem(self: *FrameContext, i: u64) *render.rhi.Semaphore {
        return &self.image_available_sems[i % self.frame_count];
    }
};

pub fn main() !void {
    var rhi: render.rhi.Rhi = try .init();
    var adapters: [8]render.rhi.Adapter = undefined;
    _ = try rhi.enumerateAdapters(&adapters);
    var window: platform.Window = try .init(600, 400, "hello");
    defer window.deinit();
    var device = try rhi.createDevice(&adapters[0]);
    var swapchain = try render.rhi.Swapchain.init(&rhi, &device, window.handle.?, 600, 400, render.Format.r8g8b8a8_unorm, 2);
    var queue = &device.graphics_queue;
    const clear_color: render.rhi.Color = .{ .r = 0.0, .g = 0.2, .b = 0.4, .a = 1.0 };
    var i: u64 = 0;
    var frame_context: FrameContext = try .init(&device, 2);
    var v_buffer: render.rhi.Buffer = try device.createBuffer(2048, .{ .vertex_buffer = true });
    defer device.destroyBuffer(&v_buffer);

    log.debug("Swapchain image count: {d}", .{swapchain.image_count});

    while (true) {
        var cmd_buffer = frame_context.getBuffer(i);
        const image_available_sem = frame_context.getImageAvailableSem(i);

        window.processMessages();

        // TEST
        log.debug("Frame: {d}", .{i});

        // TODO: Wait for frame counter
        try device.waitSemaphore(&frame_context.frame_sem, i -| frame_context.frame_count);

        log.debug("Acquire next", .{});
        try swapchain.acquireNextImage(image_available_sem);
        try cmd_buffer.open();
        log.debug("Transition 1", .{});
        cmd_buffer.transitionImage(swapchain.cur_image(), .undefined, .transfer_dst);
        cmd_buffer.clearRt(swapchain.cur_image(), .transfer_dst, clear_color);
        log.debug("Transition 2", .{});
        cmd_buffer.transitionImage(swapchain.cur_image(), .transfer_dst, .present_src);
        log.debug("Closing", .{});
        try cmd_buffer.close();
        log.debug("Submitting (image index: {d}, wait: {d}, signal: {d})", .{
            swapchain.current_image_index,
            @intFromPtr(image_available_sem),
            @intFromPtr(swapchain.cur_render_complete_sem()),
        });
        try queue.submit(
            cmd_buffer,
            image_available_sem,
            &.{
                .{ .semaphore = swapchain.cur_render_complete_sem(), .signal_value = 1, .stage_mask = .{ .all_commands = true } },
                .{ .semaphore = &frame_context.frame_sem, .signal_value = i, .stage_mask = .{ .all_commands = true } },
            },
        );
        log.debug("Presenting", .{});
        try swapchain.present();
        log.debug("Done", .{});

        i += 1;
    }
}
