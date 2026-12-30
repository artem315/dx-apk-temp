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
        assertTrue(new File(out, "shader_fixes.log").isFile());
    }
}
