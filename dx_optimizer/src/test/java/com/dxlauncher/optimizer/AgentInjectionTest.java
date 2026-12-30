package com.dxlauncher.optimizer;

import org.junit.Test;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.TimeUnit;

import static org.junit.Assert.assertTrue;

/**
 * Сквозной тест: отдельная JVM с -javaagent:dx_optimizer.jar запускает «игру» с поддельными классами LWJGL.
 * Проверяет, что внедрённый код реально вызывается (исходник шейдера исправлен, кадры посчитаны).
 */
public class AgentInjectionTest {
    @Test
    public void agentPatchesShaderSourceAndCountsFrames() throws Exception {
        File agent = new File(System.getProperty("dx.agentJar"));
        File out = Files.createTempDirectory("dxagent").toFile();
        String cp = System.getProperty("java.class.path");
        String java = System.getProperty("java.home") + "/bin/java";
        List<String> cmd = Arrays.asList(java,
                "-javaagent:" + agent.getAbsolutePath() + "=patches=shader_fix;benchmark=true;benchWarmupMs=0;outputDir=" + out.getAbsolutePath(),
                "-cp", cp, "com.dxlauncher.optimizer.fake.FakeGame", "1500");
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        String log = new String(ClasspathProbe.readAll(p.getInputStream()), StandardCharsets.UTF_8);
        assertTrue("JVM не завершилась", p.waitFor(120, TimeUnit.SECONDS));
        System.out.println(log);
        assertTrue(log, log.contains("SINGLE:true"));
        assertTrue(log, log.contains("ARRAY:true"));
        assertTrue(log, log.contains("SWAPS:1500"));

        File[] benches = new File(out, "benchmarks").listFiles();
        assertTrue("нет файла бенчмарка", benches != null && benches.length == 1);
        String json = new String(Files.readAllBytes(benches[0].toPath()), StandardCharsets.UTF_8);
        System.out.println(json);
        assertTrue(json, json.contains("\"frames\": 1499"));
        assertTrue(json, json.contains("\"low1Fps\""));
        String report = new String(Files.readAllBytes(new File(out, "optimizer_report.json").toPath()), StandardCharsets.UTF_8);
        System.out.println(report);
        assertTrue(report, report.contains("\"id\": \"shader_fix\", \"status\": \"applied\""));
        assertTrue(report, report.contains("\"shadersChanged\": 2"));
        assertTrue(new File(out, "shader_fixes.log").isFile());
    }

    private static String runVulkan(File out, File libs, String deviceResult) throws Exception {
        File agent = new File(System.getProperty("dx.agentJar"));
        String java = System.getProperty("java.home") + "/bin/java";
        List<String> cmd = Arrays.asList(java,
                "-javaagent:" + agent.getAbsolutePath() + "=vulkanDiag=true;outputDir=" + out.getAbsolutePath(),
                "-Dorg.lwjgl.librarypath=" + libs.getAbsolutePath(), "-Dos.version=Android-15",
                "-cp", System.getProperty("java.class.path"), "com.dxlauncher.optimizer.fake.FakeVulkanGame", deviceResult);
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        String log = new String(ClasspathProbe.readAll(p.getInputStream()), StandardCharsets.UTF_8);
        assertTrue("JVM не завершилась", p.waitFor(120, TimeUnit.SECONDS));
        System.out.println(log);
        return log;
    }

    private static void fakeElf(File f) throws Exception {
        String arch = System.getProperty("os.arch");
        int machine = arch.contains("aarch64") ? 183 : 62;
        byte[] elf = new byte[64];
        elf[0] = 0x7f; elf[1] = 'E'; elf[2] = 'L'; elf[3] = 'F'; elf[4] = 2; elf[5] = 1;
        elf[18] = (byte) machine;
        Files.write(f.toPath(), elf);
    }

    @Test
    public void vulkanDiagReportsRealResults() throws Exception {
        File out = Files.createTempDirectory("dxvk").toFile();
        File libs = Files.createTempDirectory("dxlibs").toFile();
        fakeElf(new File(libs, "liblwjgl_vma.so"));
        fakeElf(new File(libs, "libshaderc.so"));
        String log = runVulkan(out, libs, "0");
        assertTrue(log, log.contains("RESULTS:0,Mali-G925-Immortalis MC11,0,0,0,1000001003"));
        for (String line : new String[]{"[DX Vulkan] ARM64 native libraries: OK", "[DX Vulkan] Vulkan loader: OK",
                "[DX Vulkan] Vulkan Instance: OK", "[DX Vulkan] Physical Device: Mali-G925-Immortalis MC11",
                "[DX Vulkan] Logical Device: OK", "[DX Vulkan] LWJGL VMA: OK", "[DX Vulkan] Swapchain: OK",
                "[DX Vulkan] Renderer initialized: OK"}) {
            assertTrue(line + "\n" + log, log.contains(line));
        }
        String json = new String(Files.readAllBytes(new File(out, "vulkan_diag.json").toPath()), StandardCharsets.UTF_8);
        assertTrue(json, json.contains("\"device\": \"OK\""));

        File out2 = Files.createTempDirectory("dxvk2").toFile();
        File empty = Files.createTempDirectory("dxnolibs").toFile();
        String failed = runVulkan(out2, empty, "-3");
        assertTrue(failed, failed.contains("[DX Vulkan] ARM64 native libraries: FAILED"));
        assertTrue(failed, failed.contains("[DX Vulkan] Logical Device: FAILED VkResult=-3 (VK_ERROR_INITIALIZATION_FAILED)"));
        assertTrue("нет стека вызова", failed.contains("stack at Logical Device") && failed.contains("FakeVulkanGame.main"));
        assertTrue(!failed.contains("[DX Vulkan] Logical Device: OK"));
    }

    private static String runRenderer(boolean agent, File out) throws Exception {
        String java = System.getProperty("java.home") + "/bin/java";
        List<String> cmd = new java.util.ArrayList<>(Arrays.asList(java, "-cp", System.getProperty("java.class.path"),
                "net.vulkanmod.vulkan.Renderer"));
        if (agent) {
            File jar = new File(System.getProperty("dx.agentJar"));
            cmd.add(1, "-javaagent:" + jar.getAbsolutePath() + "=vulkanDiag=true;outputDir=" + out.getAbsolutePath());
        }
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        String log = new String(ClasspathProbe.readAll(p.getInputStream()), StandardCharsets.UTF_8);
        assertTrue("JVM не завершилась", p.waitFor(120, TimeUnit.SECONDS));
        System.out.println(log);
        return log;
    }

    @Test
    public void vulkanModSwapchainRecreateKeepsSyncObjectsMatched() throws Exception {
        File out = Files.createTempDirectory("dxvm").toFile();
        String broken = runRenderer(false, out);
        assertTrue(broken, broken.contains("IndexOutOfBoundsException") && broken.contains("Index 6 out of bounds for length 6"));

        String fixed = runRenderer(true, out);
        assertTrue(fixed, fixed.contains("ALIVE:8 SEMAPHORES:4"));
        String report = new String(Files.readAllBytes(new File(out, "optimizer_report.json").toPath()), StandardCharsets.UTF_8);
        assertTrue(report, report.contains("\"id\": \"vulkanmod_swapchain\", \"status\": \"applied\", \"sites\": 1"));
    }
}
