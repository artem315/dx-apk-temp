package com.dxlauncher.optimizer;

import com.dxlauncher.optimizer.bench.BenchRecorder;
import com.dxlauncher.optimizer.patch.FrameHookPatch;
import com.dxlauncher.optimizer.patch.MinecraftVulkanPatch;
import com.dxlauncher.optimizer.patch.VulkanDiagPatch;
import com.dxlauncher.optimizer.patch.VulkanModSwapchainPatch;
import com.dxlauncher.optimizer.patch.LazyDfuPatch;
import com.dxlauncher.optimizer.patch.NarratorPatch;
import com.dxlauncher.optimizer.patch.Patch;
import com.dxlauncher.optimizer.patch.ShaderSourcePatch;
import com.dxlauncher.optimizer.shader.ShaderFixerService;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.nio.charset.StandardCharsets;
import java.security.ProtectionDomain;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * DX Optimizer: Java-агент, который меняет байткод классов игры в памяти при загрузке.
 * Файлы игры на диске не изменяются, поэтому «откат» — это просто запуск без агента.
 */
public final class DxAgent {
    private static final List<Patch> sActive = new ArrayList<>();
    private static final Map<String, String> sSkipped = new LinkedHashMap<>();
    private static DxConfig sConfig;
    private static ShaderFixerService sShaderFixer;

    private DxAgent() {
    }

    /** Все патчи агента. Порядок важен только для журнала. */
    public static List<Patch> allPatches() {
        List<Patch> list = new ArrayList<>();
        list.add(new LazyDfuPatch());
        list.add(new NarratorPatch());
        list.add(new ShaderSourcePatch());
        list.add(new FrameHookPatch());
        list.add(new VulkanDiagPatch());
        list.add(new VulkanModSwapchainPatch());
        list.add(new MinecraftVulkanPatch());
        return list;
    }

    public static void premain(String args, Instrumentation inst) {
        try {
            sConfig = DxConfig.load(args);
            DxLog.open(sConfig.outputDir);
            DxLog.info("profile " + sConfig.profile + ", enabled: " + sConfig.patches);

            ClasspathProbe probe = new ClasspathProbe(
                    sConfig.classpath.isEmpty() ? System.getProperty("java.class.path") : sConfig.classpath);
            for (Patch patch : allPatches()) {
                boolean wanted = sConfig.enabled(patch.id()) || ("benchmark".equals(patch.id()) && sConfig.benchmark)
                        || (sConfig.vulkanDiag && ("vulkan_diag".equals(patch.id()) || "vulkanmod_swapchain".equals(patch.id())))
                        || (sConfig.minecraftVulkan && ("vulkan_diag".equals(patch.id()) || "mc_vulkan_divisor".equals(patch.id())));
                if (!wanted) continue;
                String reason = patch.checkCompatibility(probe, sConfig);
                if (reason != null) {
                    sSkipped.put(patch.id(), reason);
                    DxLog.info("patch " + patch.id() + " skipped (incompatible)");
                    continue;
                }
                sActive.add(patch);
            }

            if (isActive("lazy_dfu")) {
                System.getProperties().put(LazyDfuPatch.NOOP_EXECUTOR_KEY, new LazyDfuPatch.NoopExecutor());
            }
            if (isActive("shader_fix")) {
                sShaderFixer = new ShaderFixerService(sConfig.outputDir);
                System.getProperties().put(ShaderSourcePatch.FIXER_KEY, sShaderFixer);
            }
            if (isActive("benchmark")) {
                BenchRecorder recorder = new BenchRecorder(sConfig, DxAgent::reportJson);
                System.getProperties().put(FrameHookPatch.SINK_KEY, recorder);
                recorder.start();
            }
            if (isActive("vulkan_diag")) {
                VulkanDiag diag = new VulkanDiag(sConfig.outputDir);
                diag.checkNatives();
                System.getProperties().put(VulkanDiagPatch.SINK_KEY, diag);
            }
            if (isActive("mc_vulkan_divisor")) {
                System.getProperties().put(MinecraftVulkanPatch.CHECK_KEY, new VulkanDivisorCheck());
            }
            Runtime.getRuntime().addShutdownHook(new Thread(DxAgent::writeReport, "DX-Optimizer-report"));
            if (!sActive.isEmpty()) inst.addTransformer(new Transformer());
            writeReport();
        } catch (Throwable t) {
            // Агент никогда не должен мешать запуску игры.
            DxLog.error("agent disabled after an error", t);
        }
    }

    private static boolean isActive(String id) {
        for (Patch p : sActive) if (p.id().equals(id)) return true;
        return false;
    }

    static final class Transformer implements ClassFileTransformer {
        @Override
        public byte[] transform(ClassLoader loader, String className, Class<?> classBeingRedefined,
                                ProtectionDomain protectionDomain, byte[] classfileBuffer) {
            if (className == null || classBeingRedefined != null) return null;
            byte[] current = classfileBuffer;
            boolean changed = false;
            for (Patch patch : sActive) {
                if (!patch.wantsClass(className) || !patch.quickMatch(current)) continue;
                try {
                    byte[] out = patch.transform(loader, className, current);
                    if (out != null) {
                        current = out;
                        changed = true;
                        DxLog.info("patch " + patch.id() + " applied to " + className);
                    }
                } catch (Throwable t) {
                    DxLog.error("patch " + patch.id() + " failed on " + className + ", class left unchanged", t);
                }
            }
            return changed ? current : null;
        }
    }

    /** JSON со списком патчей: применён (и где), пропущен (почему) или выключен. */
    static String reportJson() {
        StringBuilder sb = new StringBuilder("[");
        boolean first = true;
        for (Patch p : sActive) {
            if (!first) sb.append(", ");
            first = false;
            sb.append("{\"id\": \"").append(p.id()).append("\", \"status\": \"")
                    .append(p.appliedSites() > 0 ? "applied" : "waiting").append("\", \"sites\": ").append(p.appliedSites())
                    .append(", \"classes\": [");
            boolean firstClass = true;
            for (String cls : p.appliedClasses().keySet()) {
                if (!firstClass) sb.append(", ");
                firstClass = false;
                sb.append('"').append(BenchRecorder.escape(cls)).append('"');
            }
            sb.append(']');
            if ("shader_fix".equals(p.id()) && sShaderFixer != null) {
                sb.append(", \"shadersChecked\": ").append(sShaderFixer.checkedShaders())
                        .append(", \"shadersChanged\": ").append(sShaderFixer.fixedShaders());
            }
            sb.append('}');
        }
        for (Map.Entry<String, String> e : sSkipped.entrySet()) {
            if (!first) sb.append(", ");
            first = false;
            sb.append("{\"id\": \"").append(e.getKey()).append("\", \"status\": \"skipped\", \"reason\": \"")
                    .append(BenchRecorder.escape(e.getValue())).append("\"}");
        }
        return sb.append(']').toString();
    }

    static void writeReport() {
        if (sConfig == null) return;
        try {
            File file = new File(sConfig.outputDir, "optimizer_report.json");
            String json = "{\n  \"profile\": \"" + BenchRecorder.escape(sConfig.profile) + "\",\n  \"patches\": " + reportJson() + "\n}\n";
            try (Writer w = new OutputStreamWriter(new FileOutputStream(file), StandardCharsets.UTF_8)) {
                w.write(json);
            }
        } catch (Throwable t) {
            DxLog.error("failed to write report", t);
        }
    }
}
