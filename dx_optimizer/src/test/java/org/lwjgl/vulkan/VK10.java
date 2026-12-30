package org.lwjgl.vulkan;

/** Поддельный класс LWJGL для теста агента: коды результатов задаёт тест. */
public class VK10 {
    public static int nextDevice = 0;

    public static int vkCreateInstance(Object info, Object allocator, Object out) {
        return 0;
    }

    public static int vkCreateDevice(VkPhysicalDevice pd, Object info, Object allocator, Object out) {
        return nextDevice;
    }

    public static void vkGetPhysicalDeviceProperties(VkPhysicalDevice pd, VkPhysicalDeviceProperties props) {
        props.name = "Mali-G925-Immortalis MC11";
    }
}
