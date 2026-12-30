package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;
import com.dxlauncher.optimizer.DxLog;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.FieldInsnNode;
import org.objectweb.asm.tree.FieldNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/**
 * Исправление пересоздания swapchain в VulkanMod 0.5–0.6. Renderer.recreateSwapChain() сначала пересоздаёт
 * swapchain, а потом вызывает destroySyncObjects(), который удаляет renderFinishedSemaphores в цикле до
 * swapChain.getImagesNum() — уже нового числа изображений. Список семафоров создан под старое число, поэтому
 * при росте числа изображений (на Mali 6 → 7) игра падает с IndexOutOfBoundsException, а при уменьшении
 * часть семафоров не удаляется. Патч меняет границу цикла на размер самого списка: удаляется ровно то,
 * что было создано. Цикл по fences и imageAvailableSemaphores идёт до framesNum, который меняется только
 * после удаления, поэтому его патч не трогает.
 */
public final class VulkanModSwapchainPatch extends Patch {
    static final String RENDERER = "net/vulkanmod/vulkan/Renderer";
    static final String SWAPCHAIN = "net/vulkanmod/vulkan/framebuffer/SwapChain";
    static final String SEMAPHORES = "renderFinishedSemaphores";

    @Override
    public String id() {
        return "vulkanmod_swapchain";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        return null;
    }

    @Override
    protected String[] needles() {
        return new String[]{"destroySyncObjects", "getImagesNum", SEMAPHORES};
    }

    @Override
    public boolean wantsClass(String className) {
        return className.equals(RENDERER);
    }

    @Override
    public byte[] transform(String className, byte[] bytes) {
        ClassNode cn = new ClassNode();
        new ClassReader(bytes).accept(cn, 0);
        String listDesc = null;
        for (FieldNode f : cn.fields) {
            if (f.name.equals(SEMAPHORES) && (f.access & Opcodes.ACC_STATIC) == 0) listDesc = f.desc;
        }
        boolean isInterface = "Ljava/util/List;".equals(listDesc);
        if (!isInterface && !"Ljava/util/ArrayList;".equals(listDesc)) {
            DxLog.info("patch " + id() + ": field " + SEMAPHORES + " not found (" + listDesc + "), Renderer left unchanged");
            return null;
        }
        String listOwner = listDesc.substring(1, listDesc.length() - 1);

        int sites = 0;
        for (MethodNode m : cn.methods) {
            if (!m.name.equals("destroySyncObjects") || !m.desc.equals("()V")) continue;
            for (AbstractInsnNode insn = m.instructions.getFirst(); insn != null; insn = insn.getNext()) {
                if (!isImagesNum(insn)) continue;
                AbstractInsnNode prev = insn.getPrevious();
                if (!(prev instanceof FieldInsnNode) || prev.getOpcode() != Opcodes.GETFIELD
                        || !((FieldInsnNode) prev).owner.equals(RENDERER) || !((FieldInsnNode) prev).desc.equals("L" + SWAPCHAIN + ";")) {
                    continue;
                }
                FieldInsnNode field = (FieldInsnNode) prev;
                field.name = SEMAPHORES;
                field.desc = listDesc;
                MethodInsnNode size = new MethodInsnNode(isInterface ? Opcodes.INVOKEINTERFACE : Opcodes.INVOKEVIRTUAL,
                        listOwner, "size", "()I", isInterface);
                m.instructions.set(insn, size);
                insn = size;
                sites++;
            }
        }
        if (sites != 1) {
            DxLog.info("patch " + id() + ": expected 1 getImagesNum() bound in destroySyncObjects, found " + sites
                    + ", Renderer left unchanged");
            return null;
        }
        ClassWriter cw = new ClassWriter(0);
        cn.accept(cw);
        recordApplied(className, sites);
        return cw.toByteArray();
    }

    private static boolean isImagesNum(AbstractInsnNode insn) {
        if (insn.getOpcode() != Opcodes.INVOKEVIRTUAL) return false;
        MethodInsnNode mi = (MethodInsnNode) insn;
        return mi.owner.equals(SWAPCHAIN) && mi.name.equals("getImagesNum") && mi.desc.equals("()I");
    }
}
