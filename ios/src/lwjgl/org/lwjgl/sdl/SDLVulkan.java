package org.lwjgl.sdl;

import org.lwjgl.PointerBuffer;
import org.lwjgl.vulkan.VkAllocationCallbacks;
import org.lwjgl.vulkan.VkInstance;
import org.lwjgl.vulkan.VkPhysicalDevice;

import java.nio.LongBuffer;

/** Vulkan честно объявлен недоступным: игра сама переходит на OpenGL. */
public class SDLVulkan {
    protected SDLVulkan() {}

    public static boolean SDL_Vulkan_LoadLibrary(CharSequence path) {
        return DXWindow.fail("Vulkan is not available in DX Launcher for iOS yet");
    }

    public static void SDL_Vulkan_UnloadLibrary() {}

    public static long SDL_Vulkan_GetVkGetInstanceProcAddr() {
        return 0;
    }

    public static PointerBuffer SDL_Vulkan_GetInstanceExtensions() {
        return null;
    }

    public static boolean SDL_Vulkan_CreateSurface(long window, VkInstance instance, VkAllocationCallbacks allocator, LongBuffer surface) {
        return DXWindow.fail("Vulkan is not available in DX Launcher for iOS yet");
    }

    public static boolean SDL_Vulkan_GetPresentationSupport(VkInstance instance, VkPhysicalDevice device, int family) {
        return false;
    }
}
