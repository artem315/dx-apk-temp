package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;

import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

import java.util.Set;
import java.util.concurrent.Executor;

/**
 * Ленивый DataFixerUpper (то же, что мод LazyDFU, но патчем байткода).
 *
 * <p>При старте Minecraft вызывает {@code DataFixerBuilder.build(executor)} (DFU 4.x, MC 1.14–1.17) или
 * {@code buildOptimized(types, executor)} (DFU 6.x, MC 1.18–1.20.4). Эти методы сразу возвращают готовый
 * DataFixer, а в executor отправляют задачи, которые заранее строят правила конвертации старых форматов
 * мира. Результат задач никто не ждёт — это только «прогрев» кэша, который на телефоне занимает ядра CPU
 * во время загрузки и первых минут игры.
 *
 * <p>Патч передаёт вместо executor пустой исполнитель: задачи прогрева не запускаются, а нужные правила
 * строятся по требованию при первом обновлении старого мира (DFU и так умеет это делать). Механика, сеть и
 * формат сохранений не меняются.
 */
public final class LazyDfuPatch extends Patch {
    public static final String NOOP_EXECUTOR_KEY = "dx.optimizer.noopExecutor";
    static final String BUILDER = "com/mojang/datafixers/DataFixerBuilder";
    static final String SUFFIX = "Ljava/util/concurrent/Executor;)Lcom/mojang/datafixers/DataFixer;";

    /** Исполнитель, который отбрасывает задачи прогрева. */
    public static final class NoopExecutor implements Executor {
        @Override
        public void execute(Runnable command) {
        }
    }

    @Override
    public String id() {
        return "lazy_dfu";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        Set<String> methods = probe.methodsOf(BUILDER);
        if (methods == null) return "в classpath нет DataFixerUpper (Minecraft до 1.13)";
        for (String m : methods) {
            if (isTarget(m.substring(0, m.indexOf('(')), m.substring(m.indexOf('(')))) return null;
        }
        return "в этой версии DFU (1.20.5+) прогрев устроен иначе: патч к ней не применяется";
    }

    static boolean isTarget(String name, String descriptor) {
        return ("build".equals(name) || "buildOptimized".equals(name)) && descriptor.endsWith(SUFFIX);
    }

    @Override
    protected String[] needles() {
        return new String[]{BUILDER, "build"};
    }

    @Override
    public boolean wantsClass(String className) {
        return !className.startsWith("com/mojang/datafixers/");
    }

    @Override
    public byte[] transform(String className, byte[] bytes) {
        CallSiteRewriter rewriter = new CallSiteRewriter() {
            @Override
            protected boolean rewrite(MethodVisitor mv, int opcode, String owner, String name, String descriptor, boolean itf) {
                if (opcode != Opcodes.INVOKEVIRTUAL || !BUILDER.equals(owner) || !isTarget(name, descriptor)) return false;
                // Стек: builder, [types], executor -> заменяем верхний executor на пустой.
                mv.visitInsn(Opcodes.POP);
                mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/System", "getProperties", "()Ljava/util/Properties;", false);
                mv.visitLdcInsn(NOOP_EXECUTOR_KEY);
                mv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, "java/util/Hashtable", "get", "(Ljava/lang/Object;)Ljava/lang/Object;", false);
                mv.visitTypeInsn(Opcodes.CHECKCAST, "java/util/concurrent/Executor");
                mv.visitMethodInsn(opcode, owner, name, descriptor, false);
                return true;
            }
        };
        byte[] out = rewriter.run(bytes);
        if (out != null) recordApplied(className, rewriter.sites());
        return out;
    }
}
