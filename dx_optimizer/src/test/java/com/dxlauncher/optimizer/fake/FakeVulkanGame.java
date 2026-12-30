package com.dxlauncher.optimizer.fake;

import org.lwjgl.util.vma.Vma;
import org.lwjgl.vulkan.KHRSwapchain;
import org.lwjgl.vulkan.VK10;
import org.lwjgl.vulkan.VkPhysicalDevice;
import org.lwjgl.vulkan.VkPhysicalDeviceProperties;

/** «Мод на Vulkan» для теста диагностики: порядок вызовов как при запуске VulkanMod. */
public class FakeVulkanGame {
    public static void main(String[] args) {
        if (args.length > 0) VK10.nextDevice = Integer.parseInt(args[0]);
        int r = VK10.vkCreateInstance(null, null, null);
        VkPhysicalDevice pd = new VkPhysicalDevice();
        VkPhysicalDeviceProperties props = new VkPhysicalDeviceProperties();
        VK10.vkGetPhysicalDeviceProperties(pd, props);
        int d = VK10.vkCreateDevice(pd, null, null, null);
        int v = Vma.vmaCreateAllocator(null, null);
        int s = KHRSwapchain.vkCreateSwapchainKHR(null, null, null, null);
        int p = KHRSwapchain.vkQueuePresentKHR(null, null);
        System.out.println("RESULTS:" + r + "," + props.deviceNameString() + "," + d + "," + v + "," + s + "," + p);
    }
}
