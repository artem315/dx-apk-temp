package com.dxlauncher.optimizer;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Properties;
import java.util.Set;

/**
 * Настройки агента. Лаунчер пишет их в properties-файл и передаёт путь в -javaagent:dx_optimizer.jar=путь.
 */
public final class DxConfig {
    public final Set<String> patches;
    public final boolean benchmark;
    public final File outputDir;
    public final String profile;
    public final String renderer;
    public final String mainClass;
    public final long benchWarmupMs;
    /** Библиотеки игры для проверки совместимости; пусто — java.class.path (на iOS он дополняется после агента). */
    public final String classpath;
    /** В сборке есть VulkanMod: диагностика [DX Vulkan] и исправление пересоздания swapchain. */
    public final boolean vulkanDiag;
    /** Официальный Vulkan-бэкенд Minecraft 26.2+: диагностика [DX Vulkan] и необязательный vertex divisor. */
    public final boolean minecraftVulkan;

    private DxConfig(Set<String> patches, boolean benchmark, File outputDir, String profile, String renderer, String mainClass,
                     long benchWarmupMs, boolean vulkanDiag, boolean minecraftVulkan, String classpath) {
        this.patches = Collections.unmodifiableSet(patches);
        this.benchmark = benchmark;
        this.outputDir = outputDir;
        this.profile = profile;
        this.renderer = renderer;
        this.mainClass = mainClass;
        this.benchWarmupMs = benchWarmupMs;
        this.vulkanDiag = vulkanDiag;
        this.minecraftVulkan = minecraftVulkan;
        this.classpath = classpath;
    }

    public boolean enabled(String patchId) {
        return patches.contains(patchId);
    }

    public static DxConfig load(String agentArgs) throws IOException {
        Properties p = new Properties();
        if (agentArgs != null && !agentArgs.isEmpty()) {
            File file = new File(agentArgs);
            if (file.isFile()) {
                try (Reader r = new InputStreamReader(new FileInputStream(file), StandardCharsets.UTF_8)) {
                    p.load(r);
                }
            } else {
                // Короткая форма для тестов: patches=a,b;benchmark=true
                for (String pair : agentArgs.split(";")) {
                    int eq = pair.indexOf('=');
                    if (eq > 0) p.setProperty(pair.substring(0, eq).trim(), pair.substring(eq + 1).trim());
                }
            }
        }
        Set<String> patches = new LinkedHashSet<>();
        for (String id : p.getProperty("patches", "").split(",")) {
            if (!id.trim().isEmpty()) patches.add(id.trim());
        }
        String out = p.getProperty("outputDir", System.getProperty("user.dir") + File.separator + "dx");
        return new DxConfig(
                patches,
                Boolean.parseBoolean(p.getProperty("benchmark", "false")),
                new File(out),
                p.getProperty("profile", "BALANCED"),
                p.getProperty("renderer", "unknown"),
                p.getProperty("mainClass", ""),
                Long.parseLong(p.getProperty("benchWarmupMs", "5000")),
                Boolean.parseBoolean(p.getProperty("vulkanDiag", "false")),
                Boolean.parseBoolean(p.getProperty("minecraftVulkan", "false")),
                p.getProperty("classpath", ""));
    }
}
