package com.dxlauncher.optimizer;

import com.dxlauncher.optimizer.patch.MinecraftVulkanPatch;

import java.lang.reflect.Method;
import java.util.Collection;
import java.util.function.Consumer;

/**
 * Вызывается из pipeline Minecraft только когда формату вершин нужен делитель больше 1. Если ни
 * VK_EXT_vertex_attribute_divisor, ни VK_KHR_vertex_attribute_divisor не включены на устройстве, такой pipeline
 * собрать нельзя, и игра останавливается с понятной ошибкой вместо неверного вызова драйвера.
 */
public final class VulkanDivisorCheck implements Consumer<Object> {
    private volatile Boolean enabled;

    @Override
    public void accept(Object device) {
        Boolean known = enabled;
        if (known == null) {
            known = divisorEnabled(device);
            enabled = known;
            String line = "[DX Vulkan] Vertex divisor > 1 requested, divisor extension on the device: "
                    + (known == null ? "unknown" : known ? "yes" : "no");
            System.out.println(line);
            DxLog.info(line);
        }
        if (Boolean.FALSE.equals(known)) {
            throw new IllegalStateException("[DX Vulkan] A pipeline needs a vertex attribute divisor greater than 1, but the driver has neither "
                    + MinecraftVulkanPatch.EXT + " nor " + MinecraftVulkanPatch.KHR + ". Use OpenGL for this instance.");
        }
    }

    /** null, если список расширений устройства прочитать не удалось. */
    static Boolean divisorEnabled(Object device) {
        try {
            Object info = device.getClass().getMethod("getDeviceInfo").invoke(device);
            for (Method m : info.getClass().getMethods()) {
                if (m.getParameterCount() != 0 || !Collection.class.isAssignableFrom(m.getReturnType())) continue;
                Collection<?> c = (Collection<?>) m.invoke(info);
                if (c == null || c.isEmpty() || !(c.iterator().next() instanceof String)) continue;
                boolean extensions = false;
                for (Object o : c) {
                    String s = String.valueOf(o);
                    if (s.endsWith(" (D)")) extensions = true;
                    if (s.equals(MinecraftVulkanPatch.EXT + " (D)") || s.equals(MinecraftVulkanPatch.KHR + " (D)")) return true;
                }
                if (extensions) return false;
            }
        } catch (Throwable t) {
            DxLog.error("vertex divisor check", t);
        }
        return null;
    }
}
