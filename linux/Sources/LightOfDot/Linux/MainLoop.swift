import CSoup
import Foundation

// libdispatch's own door for a main loop that is not its own; CoreFoundation's run loop uses the same two.
@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func dispatchMainQueueHandle() -> Int32

@_silgen_name("_dispatch_main_queue_callback_4CF")
private func dispatchMainQueueDrain(_ message: UnsafeMutableRawPointer?)

/// Joins Swift's main queue to GLib's main loop.
///
/// The shared parts of the app run on the main actor and wait with `Task.sleep`. Swift hands such work to
/// the main dispatch queue, which nobody empties in a GTK program: GLib's loop owns the main thread and
/// knows nothing of it. libdispatch signals on a file descriptor whenever the queue has work; this watches
/// that descriptor from GLib's loop and empties the queue there, on the main thread.
enum MainLoop {
    private static var source: guint = 0

    /// Call once, on the main thread, before the loop runs.
    static func attachSwiftMainQueue() {
        guard source == 0 else { return }
        let handle = dispatchMainQueueHandle()
        source = g_unix_fd_add(handle, G_IO_IN, { descriptor, _, _ in
            // The descriptor is an eventfd; reading it takes the signal back. It never blocks: GLib has just
            // said there is something to read, and libdispatch opens it non-blocking.
            var count: UInt64 = 0
            _ = read(descriptor, &count, MemoryLayout<UInt64>.size)
            dispatchMainQueueDrain(nil)
            return 1 // keep watching
        }, nil)
    }
}
