package com.dxlauncher.optimizer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import com.dxlauncher.optimizer.patch.MinecraftVulkanPatch;

import org.junit.Test;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.FieldNode;
import org.objectweb.asm.tree.LdcInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.analysis.Analyzer;
import org.objectweb.asm.tree.analysis.BasicVerifier;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Патч mc_vulkan_divisor на настоящих клиентах Minecraft: DX_TEST_MC_JARS=путь1.jar:путь2.jar (26.3, 26.4-snapshot-…).
 */
public class MinecraftVulkanPatchTest {
    private static final String SETS = "com/mojang/renderpearl/backend/vulkan/VulkanFeatureSets";
    private static final String PIPELINE = "com/mojang/renderpearl/backend/vulkan/VulkanRenderPipeline";

    private static List<File> jars() {
        String env = System.getenv("DX_TEST_MC_JARS");
        List<File> out = new ArrayList<>();
        if (env == null) return out;
        for (String p : env.split(File.pathSeparator)) {
            File f = new File(p);
            if (f.isFile()) out.add(f);
        }
        return out;
    }

    private static byte[] read(ZipFile z, String name) throws Exception {
        ZipEntry e = z.getEntry(name + ".class");
        if (e == null) return null;
        try (InputStream in = z.getInputStream(e)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] b = new byte[16384];
            int n;
            while ((n = in.read(b)) > 0) out.write(b, 0, n);
            return out.toByteArray();
        }
    }

    private static ClassNode node(byte[] bytes) {
        ClassNode cn = new ClassNode();
        new ClassReader(bytes).accept(cn, 0);
        return cn;
    }

    private static void verify(ClassNode cn) throws Exception {
        for (MethodNode m : cn.methods) {
            if ((m.access & (Opcodes.ACC_ABSTRACT | Opcodes.ACC_NATIVE)) != 0) continue;
            new Analyzer<>(new BasicVerifier()).analyze(cn.name, m);
        }
    }

    private static Set<String> ldcStrings(MethodNode m) {
        Set<String> s = new LinkedHashSet<>();
        for (AbstractInsnNode i = m.instructions.getFirst(); i != null; i = i.getNext()) {
            if (i instanceof LdcInsnNode && ((LdcInsnNode) i).cst instanceof String) s.add((String) ((LdcInsnNode) i).cst);
        }
        return s;
    }

    private static MethodNode method(ClassNode cn, String name) {
        for (MethodNode m : cn.methods) if (m.name.equals(name)) return m;
        return null;
    }

    @Test
    public void realClients() throws Exception {
        List<File> jars = jars();
        assumeTrue("DX_TEST_MC_JARS не задан", !jars.isEmpty());
        MinecraftVulkanPatch patch = new MinecraftVulkanPatch();
        for (File jar : jars) {
            try (ZipFile z = new ZipFile(jar)) {
                byte[] sets = read(z, SETS);
                byte[] pipeline = read(z, PIPELINE);
                if (sets == null) {
                    System.out.println(jar.getName() + ": нет renderpearl (26.2 и старше), патч не нужен");
                    continue;
                }
                assertTrue(patch.quickMatch(sets) && patch.quickMatch(pipeline));

                ClassNode before = node(sets);
                MethodNode clinitBefore = method(before, "<clinit>");
                assertTrue(ldcStrings(clinitBefore).contains(MinecraftVulkanPatch.EXT));

                byte[] patchedSets = patch.transform(new ClassLoader(null) {
                    @Override
                    public InputStream getResourceAsStream(String name) {
                        try {
                            return z.getInputStream(z.getEntry(name));
                        } catch (Exception e) {
                            return null;
                        }
                    }
                }, SETS, sets);
                assertNotNull(jar.getName() + ": VulkanFeatureSets не изменён", patchedSets);
                ClassNode after = node(patchedSets);
                verify(after);
                Set<String> fields = new LinkedHashSet<>();
                for (FieldNode f : after.fields) fields.add(f.name);
                assertTrue(fields.containsAll(Arrays.asList("dx$divisorExt", "dx$divisorKhr")));
                Set<String> strings = ldcStrings(method(after, "<clinit>"));
                assertTrue(strings.contains("DX: " + MinecraftVulkanPatch.EXT));
                assertTrue(strings.contains("DX: " + MinecraftVulkanPatch.KHR));
                int extUses = 0;
                for (AbstractInsnNode i = method(after, "<clinit>").instructions.getFirst(); i != null; i = i.getNext()) {
                    if (i instanceof LdcInsnNode && MinecraftVulkanPatch.EXT.equals(((LdcInsnNode) i).cst)) extUses++;
                }
                assertEquals("EXT остаётся только в необязательном наборе", 1, extUses);
                int adds = 0;
                for (AbstractInsnNode i = method(after, "optionalFeatureSets").instructions.getFirst(); i != null; i = i.getNext()) {
                    if (i instanceof MethodInsnNode && ((MethodInsnNode) i).name.equals("add")) adds++;
                }
                assertEquals(2, adds);
                assertNull("второй раз не патчится", patch.transform(null, SETS, patchedSets));

                byte[] patchedPipeline = patch.transform(null, PIPELINE, pipeline);
                assertNotNull(jar.getName() + ": VulkanRenderPipeline не изменён", patchedPipeline);
                ClassNode p = node(patchedPipeline);
                verify(p);
                boolean check = false;
                for (AbstractInsnNode i = method(p, "compile").instructions.getFirst(); i != null; i = i.getNext()) {
                    if (i instanceof LdcInsnNode && MinecraftVulkanPatch.CHECK_KEY.equals(((LdcInsnNode) i).cst)) check = true;
                }
                assertTrue(check);
                assertFalse(Arrays.equals(pipeline, patchedPipeline));
                System.out.println(jar.getName() + ": VulkanFeatureSets и VulkanRenderPipeline изменены, верификатор ASM без ошибок");
            }
        }
    }

    @Test
    public void divisorCheckReadsDeviceExtensions() {
        assertEquals(Boolean.TRUE, VulkanDivisorCheck.divisorEnabled(new FakeDevice(Arrays.asList("VK_KHR_swapchain (D)", MinecraftVulkanPatch.KHR + " (D)"))));
        assertEquals(Boolean.FALSE, VulkanDivisorCheck.divisorEnabled(new FakeDevice(Arrays.asList("VK_KHR_swapchain (D)", "VK_KHR_surface (I)"))));
        assertNull(VulkanDivisorCheck.divisorEnabled(new Object()));
        try {
            new VulkanDivisorCheck().accept(new FakeDevice(Arrays.asList("VK_KHR_swapchain (D)")));
            throw new AssertionError("без расширения должна быть ошибка");
        } catch (IllegalStateException expected) {
            assertTrue(expected.getMessage().contains(MinecraftVulkanPatch.EXT));
        }
        new VulkanDivisorCheck().accept(new FakeDevice(Arrays.asList(MinecraftVulkanPatch.EXT + " (D)")));
    }

    public static final class FakeDevice {
        private final Info info;

        FakeDevice(Collection<String> ext) {
            info = new Info(ext);
        }

        public Info getDeviceInfo() {
            return info;
        }
    }

    public static final class Info {
        private final Collection<String> ext;

        Info(Collection<String> ext) {
            this.ext = ext;
        }

        public Collection<String> underlyingExtensions() {
            return ext;
        }
    }
}
