package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;

import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/**
 * Счётчик кадров для DX Benchmark. Перед каждым показом кадра (glfwSwapBuffers в LWJGL3,
 * Display.update в LWJGL2) передаёт System.nanoTime() приёмнику агента.
 *
 * <p>Внедрённый код использует только классы java.base, а приёмник берёт из System.getProperties():
 * так он работает в любом загрузчике классов, включая модульный Forge/NeoForge 1.17+.
 */
public final class FrameHookPatch extends Patch {
    public static final String SINK_KEY = "dx.optimizer.frameSink";
    static final String GLFW = "org/lwjgl/glfw/GLFW";
    static final String DISPLAY = "org/lwjgl/opengl/Display";

    @Override
    public String id() {
        return "benchmark";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        return null;
    }

    @Override
    protected String[] needles() {
        return new String[]{"glfwSwapBuffers"};
    }

    /** Разбираем через ASM только классы, где в пуле констант есть нужный вызов. */
    @Override
    public boolean quickMatch(byte[] classBytes) {
        return containsAll(classBytes) || (contains(classBytes, DISPLAY) && contains(classBytes, "update"));
    }

    @Override
    public boolean wantsClass(String className) {
        // Сами классы LWJGL не трогаем: считаем вызовы из кода игры.
        return !className.startsWith("org/lwjgl/");
    }

    @Override
    public byte[] transform(String className, byte[] bytes) {
        CallSiteRewriter rewriter = new CallSiteRewriter() {
            @Override
            protected boolean rewrite(MethodVisitor mv, int opcode, String owner, String name, String descriptor, boolean itf) {
                boolean swap = opcode == Opcodes.INVOKESTATIC && GLFW.equals(owner) && "glfwSwapBuffers".equals(name) && "(J)V".equals(descriptor);
                boolean update = opcode == Opcodes.INVOKESTATIC && DISPLAY.equals(owner) && "update".equals(name)
                        && ("()V".equals(descriptor) || "(Z)V".equals(descriptor));
                if (!swap && !update) return false;
                emitFrameCall(mv);
                mv.visitMethodInsn(opcode, owner, name, descriptor, itf);
                return true;
            }
        };
        byte[] out = rewriter.run(bytes);
        if (out != null) recordApplied(className, rewriter.sites());
        return out;
    }

    /** ((LongConsumer) System.getProperties().get(KEY)).accept(System.nanoTime()) */
    static void emitFrameCall(MethodVisitor mv) {
        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/System", "getProperties", "()Ljava/util/Properties;", false);
        mv.visitLdcInsn(SINK_KEY);
        mv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, "java/util/Hashtable", "get", "(Ljava/lang/Object;)Ljava/lang/Object;", false);
        mv.visitTypeInsn(Opcodes.CHECKCAST, "java/util/function/LongConsumer");
        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/System", "nanoTime", "()J", false);
        mv.visitMethodInsn(Opcodes.INVOKEINTERFACE, "java/util/function/LongConsumer", "accept", "(J)V", true);
    }
}
