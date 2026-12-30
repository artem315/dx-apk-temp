package org.lwjgl.vulkan;

/** Поддельный класс LWJGL для теста агента. */
public class KHRSwapchain {
    public static int vkCreateSwapchainKHR(Object device, Object info, Object allocator, java.nio.LongBuffer out) {
        return 0;
    }

    public static int vkQueuePresentKHR(Object queue, Object info) {
        return 1000001003;
    }
}
