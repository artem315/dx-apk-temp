package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/**
 * Исправление GLSL перед компиляцией (ошибка Mali «S0027: Operand is not an lvalue» в шейдерпаках OptiFine/Iris).
 *
 * <p>В начало glShaderSource(ARB) в LWJGL внедряется вызов исправителя: исходник шейдера проходит через
 * {@link com.dxlauncher.optimizer.shader.GlslFixer}. Как и счётчик кадров, внедрённый код использует только
 * java.base, а сам исправитель берёт из System.getProperties().
 */
public final class ShaderSourcePatch extends Patch {
    public static final String FIXER_KEY = "dx.optimizer.shaderFixer";

    private static final String[] OWNERS = {
            "org/lwjgl/opengl/GL20", "org/lwjgl/opengl/GL20C", "org/lwjgl/opengl/ARBShaderObjects"
    };

    @Override
    public String id() {
        return "shader_fix";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        return null;
    }

    @Override
    protected String[] needles() {
        return new String[]{"ShaderSource"};
    }

    @Override
    public boolean wantsClass(String className) {
        for (String owner : OWNERS) {
            if (owner.equals(className)) return true;
        }
        return false;
    }

    @Override
    public byte[] transform(final String className, byte[] bytes) {
        final int[] sites = {0};
        ClassReader reader = new ClassReader(bytes);
        ClassWriter writer = new ClassWriter(reader, ClassWriter.COMPUTE_MAXS);
        reader.accept(new ClassVisitor(Opcodes.ASM9, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                MethodVisitor mv = super.visitMethod(access, name, descriptor, signature, exceptions);
                boolean isStatic = (access & Opcodes.ACC_STATIC) != 0;
                boolean hasCode = (access & (Opcodes.ACC_NATIVE | Opcodes.ACC_ABSTRACT)) == 0;
                boolean isSource = "glShaderSource".equals(name) || "glShaderSourceARB".equals(name);
                if (!isStatic || !hasCode || !isSource) return mv;
                final boolean single = "(ILjava/lang/CharSequence;)V".equals(descriptor);
                final boolean array = "(I[Ljava/lang/CharSequence;)V".equals(descriptor);
                if (!single && !array) return mv;
                sites[0]++;
                return new MethodVisitor(Opcodes.ASM9, mv) {
                    @Override
                    public void visitCode() {
                        super.visitCode();
                        // source = fixer.apply(Integer.valueOf(shader), source)
                        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/System", "getProperties", "()Ljava/util/Properties;", false);
                        mv.visitLdcInsn(FIXER_KEY);
                        mv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, "java/util/Hashtable", "get", "(Ljava/lang/Object;)Ljava/lang/Object;", false);
                        mv.visitTypeInsn(Opcodes.CHECKCAST, "java/util/function/BiFunction");
                        mv.visitVarInsn(Opcodes.ILOAD, 0);
                        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;", false);
                        mv.visitVarInsn(Opcodes.ALOAD, 1);
                        mv.visitMethodInsn(Opcodes.INVOKEINTERFACE, "java/util/function/BiFunction", "apply",
                                "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", true);
                        mv.visitTypeInsn(Opcodes.CHECKCAST, single ? "java/lang/CharSequence" : "[Ljava/lang/CharSequence;");
                        mv.visitVarInsn(Opcodes.ASTORE, 1);
                    }
                };
            }
        }, 0);
        if (sites[0] == 0) return null;
        recordApplied(className, sites[0]);
        return writer.toByteArray();
    }
}
