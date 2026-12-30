package com.dxlauncher.optimizer;

import com.dxlauncher.optimizer.shader.GlslFixer;

import org.junit.Assume;
import org.junit.Test;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.concurrent.TimeUnit;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

/**
 * Проверка исправителя на настоящем компиляторе glslangValidator (Khronos reference compiler):
 * исходный шейдер должен падать с ошибкой l-value, исправленный — компилироваться.
 */
public class GlslFixerTest {
    private static final String VARYING_WRITE = "#version 120\n"
            + "varying vec2 texcoord;\n"
            + "uniform sampler2D colortex0;\n"
            + "void main() {\n"
            + "    texcoord = texcoord * 0.5 + 0.25; // запись во varying\n"
            + "    gl_FragColor = texture2D(colortex0, texcoord);\n"
            + "}\n";

    @Test
    public void varyingWriteIsFixed() throws Exception {
        assertCompiles(VARYING_WRITE, false);
        GlslFixer.Result r = GlslFixer.fix(VARYING_WRITE);
        assertTrue(r.changed());
        assertEquals("[texcoord]", r.fixedNames.toString());
        assertCompiles(r.source, true);
    }

    /** Как в gbuffers_water.fsh SEUS PTGI HRR: локальная переменная и параметр с тем же именем, что у входа. */
    @Test
    public void shadowedNamesAreNotInputWrites() throws Exception {
        String src = "#version 330\nin vec3 viewVector;\nout vec4 fragColor;\n"
                + "vec3 parallax(in vec3 position, in vec3 viewVector) {\n  vec3 step = viewVector * 0.5;\n  return position + step;\n}\n"
                + "vec3 waves(vec3 p) {\n  vec3 viewVector = normalize(p);\n  viewVector = normalize(viewVector);\n  return parallax(p, viewVector);\n}\n"
                + "void main() {\n  fragColor = vec4(waves(viewVector), 1.0);\n}\n";
        GlslFixer.Result r = GlslFixer.fix(src);
        assertFalse("шейдер без записи во вход не должен меняться: " + r.fixedNames, r.changed());
        String real = src.replace("  fragColor = vec4", "  viewVector.x += 1.0;\n  fragColor = vec4");
        GlslFixer.Result r2 = GlslFixer.fix(real);
        assertEquals("[viewVector]", r2.fixedNames.toString());
    }

    @Test
    public void swizzleCompoundAndIncrement() throws Exception {
        String src = "#version 120\nvarying vec4 color;\nvarying float depth;\nvarying vec2 a, b;\n"
                + "void main() {\n  color.rgb *= 2.0;\n  depth++;\n  b.x = a.y;\n  gl_FragData[0] = color * depth + vec4(a, b);\n}\n";
        assertCompiles(src, false);
        GlslFixer.Result r = GlslFixer.fix(src);
        assertEquals("[color, depth, b]", r.fixedNames.toString());
        assertCompiles(r.source, true);
    }

    @Test
    public void preprocessorBranchesAreRespected() throws Exception {
        String src = "#version 120\n#define USE_FOG\n#ifdef USE_FOG\nvarying float fog;\n#else\nvarying float fogAlt;\n#endif\n"
                + "void main() {\n#ifdef USE_FOG\n  fog = clamp(fog, 0.0, 1.0);\n  gl_FragColor = vec4(fog);\n#else\n  gl_FragColor = vec4(fogAlt);\n#endif\n}\n";
        GlslFixer.Result r = GlslFixer.fix(src);
        assertEquals("[fog]", r.fixedNames.toString());
        assertCompiles(r.source, true);
        // Та же логика при выключенном макросе: присваивание тоже должно исчезнуть.
        String off = src.replace("#define USE_FOG\n", "");
        GlslFixer.Result r2 = GlslFixer.fix(off);
        assertCompiles(r2.source, true);
    }

    @Test
    public void arraysAndCoreProfileInputs() throws Exception {
        String src = "#version 330 core\nin vec2 uv[2];\nuniform float strength;\nout vec4 fragColor;\n"
                + "void main() {\n  uv[1] += vec2(strength);\n  strength = 1.0;\n  fragColor = vec4(uv[0], uv[1]) * strength;\n}\n";
        assertCompiles(src, false);
        GlslFixer.Result r = GlslFixer.fix(src);
        assertEquals("[uv, strength]", r.fixedNames.toString());
        assertCompiles(r.source, true);
    }

    @Test
    public void untouchedWhenNothingToFix() {
        String clean = "#version 120\nvarying vec2 texcoord;\nuniform sampler2D t;\nvoid main(){ vec2 tc = texcoord; gl_FragColor = texture2D(t, tc); if (texcoord.x <= 0.5 && texcoord.y != 1.0 && texcoord == tc) discard; }\n";
        GlslFixer.Result r = GlslFixer.fix(clean);
        assertFalse(r.changed());
        assertEquals(clean, r.source);
    }

    @Test
    public void vertexShadersAreNotTouched() {
        String vertex = "#version 120\nvarying vec2 texcoord;\nvoid main(){ texcoord = gl_MultiTexCoord0.xy; gl_Position = ftransform(); }\n";
        assertFalse(GlslFixer.fix(vertex).changed());
    }

    @Test
    public void idempotent() {
        String once = GlslFixer.fix(VARYING_WRITE).source;
        GlslFixer.Result twice = GlslFixer.fix(once);
        assertFalse(twice.changed());
    }

    private static void assertCompiles(String source, boolean expectOk) throws Exception {
        File glslang = new File("/usr/bin/glslangValidator");
        Assume.assumeTrue("glslangValidator не установлен", glslang.canExecute());
        File f = File.createTempFile("dxshader", ".frag");
        Files.write(f.toPath(), source.getBytes(StandardCharsets.UTF_8));
        Process p = new ProcessBuilder(glslang.getPath(), f.getPath()).redirectErrorStream(true).start();
        String out = new String(readAll(p), StandardCharsets.UTF_8);
        p.waitFor(30, TimeUnit.SECONDS);
        f.delete();
        boolean ok = p.exitValue() == 0;
        if (ok != expectOk) {
            throw new AssertionError("ожидалось " + (expectOk ? "успех" : "ошибка") + " компиляции:\n" + out + "\n---\n" + source);
        }
        if (!expectOk) assertTrue(out, out.contains("l-value"));
    }

    private static byte[] readAll(Process p) throws Exception {
        return ClasspathProbe.readAll(p.getInputStream());
    }
}
