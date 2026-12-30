package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;

import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/**
 * Диагностика Vulkan (VulkanMod и другие моды на LWJGL Vulkan). Вызовы vkCreateInstance, vkCreateDevice,
 * vmaCreateAllocator, vkCreateSwapchainKHR и vkQueuePresentKHR в коде мода дополняются передачей их
 * результата приёмнику агента; vkGetPhysicalDeviceProperties(2) — передачей заполненной структуры.
 * Поведение вызовов не меняется. Внедрённый код использует только java.base (BiConsumer из System.getProperties()).
 */
public final class VulkanDiagPatch extends Patch {
    public static final String SINK_KEY = "dx.optimizer.vulkanSink";
    static final String VK = "org/lwjgl/vulkan/VK1";
    static final String SWAPCHAIN = "org/lwjgl/vulkan/KHRSwapchain";
    static final String VMA = "org/lwjgl/util/vma/Vma";

    @Override
    public String id() {
        return "vulkan_diag";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        return null;
    }

    @Override
    protected String[] needles() {
        return new String[]{"org/lwjgl/"};
    }

    @Override
    public boolean quickMatch(byte[] classBytes) {
        return contains(classBytes, "org/lwjgl/vulkan/VK1") || contains(classBytes, SWAPCHAIN) || contains(classBytes, VMA);
    }

    @Override
    public boolean wantsClass(String className) {
        return !className.startsWith("org/lwjgl/");
    }

    /** Этап по вызову: имя для журнала или null, если вызов не интересен. */
    static String resultStage(String owner, String name, String desc) {
        if (!desc.endsWith(")I")) return null;
        if (owner.startsWith(VK)) {
            if (name.equals("vkCreateInstance")) return "instance";
            if (name.equals("vkCreateDevice")) return "device";
            if (name.equals("vkQueuePresentKHR")) return "present";
        }
        if (owner.equals(SWAPCHAIN)) {
            if (name.equals("vkCreateSwapchainKHR")) return "swapchain";
            if (name.equals("vkQueuePresentKHR")) return "present";
        }
        if (owner.equals(VMA) && name.equals("vmaCreateAllocator")) return "vma";
        return null;
    }

    static boolean isPropertiesQuery(String owner, String name, String desc) {
        return owner.startsWith(VK) && (name.equals("vkGetPhysicalDeviceProperties") || name.equals("vkGetPhysicalDeviceProperties2"))
                && desc.startsWith("(Lorg/lwjgl/vulkan/VkPhysicalDevice;Lorg/lwjgl/vulkan/VkPhysicalDeviceProperties") && desc.endsWith(")V");
    }

    @Override
    public byte[] transform(String className, byte[] bytes) {
        CallSiteRewriter rewriter = new CallSiteRewriter() {
            @Override
            protected boolean rewrite(MethodVisitor mv, int opcode, String owner, String name, String desc, boolean itf) {
                if (opcode != Opcodes.INVOKESTATIC) return false;
                String stage = resultStage(owner, name, desc);
                if (stage != null) {
                    mv.visitMethodInsn(opcode, owner, name, desc, itf);
                    // стек: [результат] -> [результат], приёмник получает (stage, Integer)
                    mv.visitInsn(Opcodes.DUP);
                    mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;", false);
                    emitSink(mv);
                    mv.visitInsn(Opcodes.SWAP);
                    mv.visitLdcInsn(stage);
                    mv.visitInsn(Opcodes.SWAP);
                    mv.visitMethodInsn(Opcodes.INVOKEINTERFACE, "java/util/function/BiConsumer", "accept", "(Ljava/lang/Object;Ljava/lang/Object;)V", true);
                    return true;
                }
                if (isPropertiesQuery(owner, name, desc)) {
                    // стек: [устройство, свойства] -> вызов -> приёмник получает ("physical", свойства)
                    mv.visitInsn(Opcodes.DUP2);
                    mv.visitMethodInsn(opcode, owner, name, desc, itf);
                    mv.visitInsn(Opcodes.SWAP);
                    mv.visitInsn(Opcodes.POP);
                    emitSink(mv);
                    mv.visitInsn(Opcodes.SWAP);
                    mv.visitLdcInsn("physical");
                    mv.visitInsn(Opcodes.SWAP);
                    mv.visitMethodInsn(Opcodes.INVOKEINTERFACE, "java/util/function/BiConsumer", "accept", "(Ljava/lang/Object;Ljava/lang/Object;)V", true);
                    return true;
                }
                return false;
            }
        };
        byte[] out = rewriter.run(bytes);
        if (out != null) recordApplied(className, rewriter.sites());
        return out;
    }

    private static void emitSink(MethodVisitor mv) {
        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/System", "getProperties", "()Ljava/util/Properties;", false);
        mv.visitLdcInsn(SINK_KEY);
        mv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, "java/util/Hashtable", "get", "(Ljava/lang/Object;)Ljava/lang/Object;", false);
        mv.visitTypeInsn(Opcodes.CHECKCAST, "java/util/function/BiConsumer");
    }
}
