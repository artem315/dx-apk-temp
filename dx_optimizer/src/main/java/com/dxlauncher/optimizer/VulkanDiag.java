package com.dxlauncher.optimizer;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.io.Writer;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.BiConsumer;

/**
 * Приёмник диагностики Vulkan. Пишет строки «[DX Vulkan] этап: OK» только после настоящего успешного
 * вызова (VK_SUCCESS или VK_SUBOPTIMAL_KHR), при ошибке — код VkResult и стек вызова.
 * Итог сохраняется в dx/vulkan_diag.json для страницы Renderers.
 */
public final class VulkanDiag implements BiConsumer<Object, Object> {
    private static final int VK_SUBOPTIMAL_KHR = 1000001003;

    private final File outputDir;
    private final Map<String, String> stages = new LinkedHashMap<>();
    private int presents;
    private int swapchains;
    private boolean loaderLogged;

    public VulkanDiag(File outputDir) {
        this.outputDir = outputDir;
    }

    /** Проверка файлов нативных библиотек до запуска игры: есть ли они и собраны ли под этот процессор. */
    public void checkNatives() {
        if (!System.getProperty("os.version", "").startsWith("Android")) {
            // На ПК LWJGL берёт нативы прямо из jar модов; файлов в папках может и не быть.
            set("natives", "ARM64 native libraries", "skipped (not Android)", true);
            return;
        }
        String arch = System.getProperty("os.arch", "");
        int expected = arch.contains("aarch64") || arch.contains("arm64") ? 183 : arch.contains("arm") ? 40
                : arch.contains("86_64") || arch.contains("amd64") ? 62 : 3;
        StringBuilder found = new StringBuilder();
        StringBuilder problems = new StringBuilder();
        for (String lib : new String[]{"liblwjgl_vma.so", "libshaderc.so"}) {
            File f = findLibrary(lib);
            if (f == null) {
                problems.append(lib).append(" не найдена в org.lwjgl.librarypath/java.library.path; ");
                continue;
            }
            int machine = elfMachine(f);
            if (machine != expected) problems.append(lib).append(" собрана для e_machine=").append(machine).append("; ");
            else found.append(lib).append(" (").append(arch).append(") ");
        }
        if (problems.length() == 0) set("natives", "ARM64 native libraries", "OK: " + found.toString().trim(), true);
        else set("natives", "ARM64 native libraries", "FAILED: " + problems.toString().trim(), false);
    }

    @Override
    public synchronized void accept(Object stage, Object value) {
        try {
            String s = String.valueOf(stage);
            if (s.equals("physical")) {
                String name = deviceName(value);
                if (name != null && !stages.containsKey("physical")) set("physical", "Physical Device", name, true);
                return;
            }
            int result = value instanceof Integer ? (Integer) value : Integer.MIN_VALUE;
            boolean ok = result == 0 || result == VK_SUBOPTIMAL_KHR;
            if (s.equals("instance") && !loaderLogged) {
                // vkCreateInstance вызвался и вернул код — значит, libvulkan.so загружена и функции найдены.
                loaderLogged = true;
                set("loader", "Vulkan loader", "OK", true);
            }
            if (s.equals("present")) {
                presents++;
                if (ok && !"OK".equals(stages.get("renderer"))) set("renderer", "Renderer initialized", "OK", true);
                else if (!ok && presents <= 3) set("renderer", "Renderer initialized", failure(result), false);
                return;
            }
            if (s.equals("swapchain") && ok && swapchains++ > 0) {
                set("swapchain_recreated", "Swapchain recreated", "OK (" + (swapchains - 1) + ")", true);
                return;
            }
            String title = s.equals("instance") ? "Vulkan Instance" : s.equals("device") ? "Logical Device"
                    : s.equals("swapchain") ? "Swapchain" : s.equals("vma") ? "LWJGL VMA" : s;
            if (ok) {
                if (!"OK".equals(stages.get(s))) set(s, title, "OK", true);
            } else {
                set(s, title, failure(result), false);
            }
        } catch (Throwable t) {
            DxLog.error("vulkan diag", t);
        }
    }

    private String failure(int result) {
        return "FAILED VkResult=" + result + " (" + resultName(result) + ")";
    }

    private void set(String key, String title, String status, boolean ok) {
        stages.put(key, status);
        String line = "[DX Vulkan] " + title + ": " + status;
        System.out.println(line);
        DxLog.info(line);
        if (!ok) {
            StringWriter sw = new StringWriter();
            new Throwable("stack at " + title).printStackTrace(new PrintWriter(sw));
            System.out.println(sw);
            DxLog.info(sw.toString());
        }
        save();
    }

    private void save() {
        try {
            StringBuilder sb = new StringBuilder("{\n  \"time\": ").append(System.currentTimeMillis())
                    .append(",\n  \"presents\": ").append(presents).append(",\n  \"swapchains\": ").append(swapchains).append(",\n  \"stages\": {");
            boolean first = true;
            for (Map.Entry<String, String> e : stages.entrySet()) {
                sb.append(first ? "\n" : ",\n").append("    \"").append(e.getKey()).append("\": \"")
                        .append(com.dxlauncher.optimizer.bench.BenchRecorder.escape(e.getValue())).append('"');
                first = false;
            }
            sb.append("\n  }\n}\n");
            try (Writer w = new OutputStreamWriter(new FileOutputStream(new File(outputDir, "vulkan_diag.json")), StandardCharsets.UTF_8)) {
                w.write(sb.toString());
            }
        } catch (Throwable ignored) {
        }
    }

    static String deviceName(Object props) {
        try {
            Method m = props.getClass().getMethod("deviceNameString");
            return String.valueOf(m.invoke(props));
        } catch (Throwable ignored) {
        }
        try {
            Object inner = props.getClass().getMethod("properties").invoke(props);
            return String.valueOf(inner.getClass().getMethod("deviceNameString").invoke(inner));
        } catch (Throwable ignored) {
        }
        return null;
    }

    static File findLibrary(String name) {
        String[] props = {System.getProperty("org.lwjgl.librarypath"), System.getProperty("java.library.path")};
        for (String p : props) {
            if (p == null) continue;
            for (String dir : p.split(File.pathSeparator)) {
                File f = new File(dir, name);
                if (f.isFile()) return f;
            }
        }
        return null;
    }

    static int elfMachine(File f) {
        byte[] h = new byte[20];
        try (java.io.InputStream in = new java.io.FileInputStream(f)) {
            if (in.read(h) != 20 || h[0] != 0x7f || h[1] != 'E') return -1;
            return (h[18] & 0xff) | ((h[19] & 0xff) << 8);
        } catch (Exception e) {
            return -1;
        }
    }

    static String resultName(int r) {
        switch (r) {
            case -1: return "VK_ERROR_OUT_OF_HOST_MEMORY";
            case -2: return "VK_ERROR_OUT_OF_DEVICE_MEMORY";
            case -3: return "VK_ERROR_INITIALIZATION_FAILED";
            case -4: return "VK_ERROR_DEVICE_LOST";
            case -6: return "VK_ERROR_LAYER_NOT_PRESENT";
            case -7: return "VK_ERROR_EXTENSION_NOT_PRESENT";
            case -8: return "VK_ERROR_FEATURE_NOT_PRESENT";
            case -9: return "VK_ERROR_INCOMPATIBLE_DRIVER";
            case -1000000000: return "VK_ERROR_SURFACE_LOST_KHR";
            case -1000000001: return "VK_ERROR_NATIVE_WINDOW_IN_USE_KHR";
            case -1000001004: return "VK_ERROR_OUT_OF_DATE_KHR";
            default: return "код " + r;
        }
    }
}
