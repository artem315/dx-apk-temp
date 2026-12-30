package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;
import com.dxlauncher.optimizer.DxLog;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.FieldInsnNode;
import org.objectweb.asm.tree.FieldNode;
import org.objectweb.asm.tree.InsnList;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.JumpInsnNode;
import org.objectweb.asm.tree.LdcInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/**
 * Официальный Vulkan-бэкенд Minecraft 26.3+ (renderpearl) требует VK_EXT_vertex_attribute_divisor, хотя
 * ванильные форматы вершин используют шаг instancing только 0 или 1. Делитель 1 — это обычный
 * VK_VERTEX_INPUT_RATE_INSTANCE из Vulkan 1.0, расширение для него не нужно.
 * <p>
 * Патч делает расширение необязательным: наборы «DX: VK_EXT_vertex_attribute_divisor» и
 * «DX: VK_KHR_vertex_attribute_divisor» включаются проверкой самой игры, только если драйвер их поддерживает
 * (у KHR те же структуры и sType, что у EXT). В pipeline структура делителя добавляется только для шага больше 1;
 * если такой шаг встретится без расширения, приёмник {@link #CHECK_KEY} останавливает игру с понятной ошибкой.
 * Возможности драйвера не подменяются.
 */
public final class MinecraftVulkanPatch extends Patch {
    public static final String CHECK_KEY = "dx.optimizer.vkDivisorCheck";
    public static final String EXT = "VK_EXT_vertex_attribute_divisor";
    public static final String KHR = "VK_KHR_vertex_attribute_divisor";
    static final String PKG = "com/mojang/renderpearl/backend/vulkan/";
    static final String FEATURE_SETS = PKG + "VulkanFeatureSets";
    static final String PIPELINE = PKG + "VulkanRenderPipeline";
    static final String DEVICE = PKG + "VulkanDevice";
    static final String FEATURE_SET = PKG + "init/FeatureSet";
    static final String VULKAN_FEATURE = PKG + "init/VulkanFeature";
    static final String PNEXT = PKG + "init/VulkanPNextStruct";
    static final String FEATURE = "vertexAttributeInstanceRateDivisor";
    static final String DIVISOR_DESC = "org/lwjgl/vulkan/VkVertexInputBindingDivisorDescriptionEXT";
    static final String DIVISOR_STATE = "org/lwjgl/vulkan/VkPipelineVertexInputDivisorStateCreateInfoEXT";
    static final String FIELD_EXT = "dx$divisorExt";
    static final String FIELD_KHR = "dx$divisorKhr";
    static final String SET_OF = "of";

    @Override
    public String id() {
        return "mc_vulkan_divisor";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        return null;
    }

    @Override
    protected String[] needles() {
        return new String[]{"vertexAttribute"};
    }

    @Override
    public boolean quickMatch(byte[] classBytes) {
        return contains(classBytes, EXT) || contains(classBytes, "vertexBindingDivisorCount");
    }

    @Override
    public boolean wantsClass(String className) {
        return className.equals(FEATURE_SETS) || className.equals(PIPELINE);
    }

    @Override
    public byte[] transform(String className, byte[] bytes) {
        return transform(null, className, bytes);
    }

    @Override
    public byte[] transform(ClassLoader loader, String className, byte[] bytes) {
        if (className.equals(PIPELINE)) {
            Result r = patchPipeline(bytes);
            if (r.bytes == null) {
                DxLog.info("patch " + id() + ": " + r.reason + ", VulkanRenderPipeline left unchanged");
                return null;
            }
            recordApplied(className, r.sites);
            return r.bytes;
        }
        byte[] pipeline = readClass(loader, PIPELINE);
        if (pipeline == null) {
            DxLog.info("patch " + id() + ": VulkanRenderPipeline.class not readable, requirement kept");
            return null;
        }
        Result dry = patchPipeline(pipeline);
        if (dry.bytes == null) {
            DxLog.info("patch " + id() + ": VulkanRenderPipeline does not match (" + dry.reason + "), requirement kept");
            return null;
        }
        Result r = patchFeatureSets(bytes);
        if (r.bytes == null) {
            DxLog.info("patch " + id() + ": " + r.reason + ", VulkanFeatureSets left unchanged");
            return null;
        }
        recordApplied(className, r.sites);
        String line = "[DX Vulkan] Minecraft Vulkan: " + EXT + " is optional now; " + EXT + " or " + KHR
                + " is enabled when the driver reports it, divisor 1 uses core VK_VERTEX_INPUT_RATE_INSTANCE";
        System.out.println(line);
        DxLog.info(line);
        return r.bytes;
    }

    static final class Result {
        final byte[] bytes;
        final int sites;
        final String reason;

        Result(byte[] bytes, int sites, String reason) {
            this.bytes = bytes;
            this.sites = sites;
            this.reason = reason;
        }

        static Result fail(String reason) {
            return new Result(null, 0, reason);
        }
    }

    static Result patchFeatureSets(byte[] bytes) {
        ClassNode cn = new ClassNode();
        new ClassReader(bytes).accept(cn, 0);
        MethodNode clinit = method(cn, "<clinit>", "()V");
        MethodNode optional = method(cn, "optionalFeatureSets", "()Ljava/util/Set;");
        if (clinit == null || optional == null) return Result.fail("<clinit> or optionalFeatureSets() not found");
        for (FieldNode f : cn.fields) {
            if (f.name.equals(FIELD_EXT)) return Result.fail("already patched");
        }

        AbstractInsnNode extLdc = null;
        for (AbstractInsnNode i = clinit.instructions.getFirst(); i != null; i = i.getNext()) {
            if (isLdc(i, EXT)) {
                if (extLdc != null) return Result.fail(EXT + " found twice in <clinit>");
                extLdc = i;
            }
        }
        if (extLdc == null) return Result.fail(EXT + " not found in <clinit>");
        MethodInsnNode extSet = nextSetOf(extLdc);
        if (extSet == null) return Result.fail("Set.of after " + EXT + " not found");

        AbstractInsnNode featureNew = null;
        String structField = null;
        for (AbstractInsnNode i = clinit.instructions.getFirst(); i != null; i = i.getNext()) {
            if (isLdc(i, FEATURE) && i.getPrevious() instanceof FieldInsnNode) {
                FieldInsnNode get = (FieldInsnNode) i.getPrevious();
                AbstractInsnNode dup = get.getPrevious();
                AbstractInsnNode nw = dup == null ? null : dup.getPrevious();
                AbstractInsnNode init = i.getNext();
                if (get.getOpcode() == Opcodes.GETSTATIC && get.owner.equals(FEATURE_SETS) && get.desc.equals("L" + PNEXT + ";")
                        && dup.getOpcode() == Opcodes.DUP && nw instanceof TypeInsnNode && nw.getOpcode() == Opcodes.NEW
                        && ((TypeInsnNode) nw).desc.equals(VULKAN_FEATURE) && isInit(init, VULKAN_FEATURE, "(L" + PNEXT + ";Ljava/lang/String;)V")) {
                    if (featureNew != null) return Result.fail(FEATURE + " found twice in <clinit>");
                    featureNew = nw;
                    structField = get.name;
                }
            }
        }
        if (featureNew == null) return Result.fail("new VulkanFeature(..., \"" + FEATURE + "\") not found");
        AbstractInsnNode featureInit = featureNew.getNext().getNext().getNext().getNext();
        MethodInsnNode featureSet = nextSetOf(featureInit);
        if (featureSet == null) return Result.fail("Set.of after " + FEATURE + " not found");
        AbstractInsnNode ctor = featureSet.getNext();
        if (!isInit(ctor, FEATURE_SET, "(Ljava/lang/String;Ljava/util/Set;Ljava/util/Set;)V") || nextSetOf(extSet) != featureSet) {
            return Result.fail("the extension and the feature are not in one FeatureSet");
        }

        String extDesc = dropOneArg(extSet.desc);
        String featureDesc = dropOneArg(featureSet.desc);
        if (extDesc == null || featureDesc == null) return Result.fail("Set.of with an array argument");

        AbstractInsnNode last = null;
        for (AbstractInsnNode i = optional.instructions.getFirst(); i != null; i = i.getNext()) {
            if (i.getOpcode() != Opcodes.ARETURN) continue;
            AbstractInsnNode prev = i.getPrevious();
            if (!(prev instanceof MethodInsnNode) || !((MethodInsnNode) prev).owner.equals("it/unimi/dsi/fastutil/objects/ObjectOpenHashSet")
                    || !((MethodInsnNode) prev).name.equals(SET_OF)) {
                return Result.fail("optionalFeatureSets() does not return a new ObjectOpenHashSet");
            }
            last = i;
        }
        if (last == null) return Result.fail("optionalFeatureSets() has no return");

        clinit.instructions.remove(extLdc);
        extSet.desc = extDesc;
        for (int k = 0; k < 5; k++) {
            AbstractInsnNode next = featureNew.getNext();
            clinit.instructions.remove(featureNew);
            featureNew = next;
        }
        featureSet.desc = featureDesc;

        cn.fields.add(new FieldNode(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC | Opcodes.ACC_FINAL, FIELD_EXT, "L" + FEATURE_SET + ";", null, null));
        cn.fields.add(new FieldNode(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC | Opcodes.ACC_FINAL, FIELD_KHR, "L" + FEATURE_SET + ";", null, null));
        for (AbstractInsnNode i = clinit.instructions.getFirst(); i != null; i = i.getNext()) {
            if (i.getOpcode() != Opcodes.RETURN) continue;
            InsnList add = new InsnList();
            add.add(newFeatureSet(EXT, structField, FIELD_EXT));
            add.add(newFeatureSet(KHR, structField, FIELD_KHR));
            clinit.instructions.insertBefore(i, add);
        }
        for (AbstractInsnNode i = optional.instructions.getFirst(); i != null; i = i.getNext()) {
            if (i.getOpcode() != Opcodes.ARETURN) continue;
            InsnList add = new InsnList();
            for (String field : new String[]{FIELD_EXT, FIELD_KHR}) {
                add.add(new InsnNode(Opcodes.DUP));
                add.add(new FieldInsnNode(Opcodes.GETSTATIC, FEATURE_SETS, field, "L" + FEATURE_SET + ";"));
                add.add(new MethodInsnNode(Opcodes.INVOKEINTERFACE, "java/util/Set", "add", "(Ljava/lang/Object;)Z", true));
                add.add(new InsnNode(Opcodes.POP));
            }
            optional.instructions.insertBefore(i, add);
        }
        ClassWriter cw = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        cn.accept(cw);
        return new Result(cw.toByteArray(), 3, null);
    }

    private static InsnList newFeatureSet(String extension, String structField, String field) {
        InsnList l = new InsnList();
        l.add(new TypeInsnNode(Opcodes.NEW, FEATURE_SET));
        l.add(new InsnNode(Opcodes.DUP));
        l.add(new LdcInsnNode("DX: " + extension));
        l.add(new LdcInsnNode(extension));
        l.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/util/Set", SET_OF, "(Ljava/lang/Object;)Ljava/util/Set;", true));
        l.add(new TypeInsnNode(Opcodes.NEW, VULKAN_FEATURE));
        l.add(new InsnNode(Opcodes.DUP));
        l.add(new FieldInsnNode(Opcodes.GETSTATIC, FEATURE_SETS, structField, "L" + PNEXT + ";"));
        l.add(new LdcInsnNode(FEATURE));
        l.add(new MethodInsnNode(Opcodes.INVOKESPECIAL, VULKAN_FEATURE, "<init>", "(L" + PNEXT + ";Ljava/lang/String;)V", false));
        l.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/util/Set", SET_OF, "(Ljava/lang/Object;)Ljava/util/Set;", true));
        l.add(new MethodInsnNode(Opcodes.INVOKESPECIAL, FEATURE_SET, "<init>", "(Ljava/lang/String;Ljava/util/Set;Ljava/util/Set;)V", false));
        l.add(new FieldInsnNode(Opcodes.PUTSTATIC, FEATURE_SETS, field, "L" + FEATURE_SET + ";"));
        return l;
    }

    static Result patchPipeline(byte[] bytes) {
        ClassNode cn = new ClassNode();
        new ClassReader(bytes).accept(cn, 0);
        int stepSites = 0;
        int checkSites = 0;
        for (MethodNode m : cn.methods) {
            for (AbstractInsnNode i = m.instructions.getFirst(); i != null; i = i.getNext()) {
                if (isStepRate(i) && i.getNext() != null && i.getNext().getOpcode() == Opcodes.IFLE && callsSoon(i.getNext(), DIVISOR_DESC, "calloc")) {
                    JumpInsnNode jump = (JumpInsnNode) i.getNext();
                    m.instructions.insertBefore(jump, new InsnNode(Opcodes.ICONST_1));
                    jump.setOpcode(Opcodes.IF_ICMPLE);
                    stepSites++;
                }
                if (isCall(i, DIVISOR_STATE, "vertexBindingDivisorCount") && i.getNext() != null && i.getNext().getOpcode() == Opcodes.IFLE) {
                    if ((m.access & Opcodes.ACC_STATIC) == 0 || !m.desc.startsWith("(L" + DEVICE + ";")) {
                        return Result.fail("divisor state is built outside a static method taking VulkanDevice");
                    }
                    InsnList check = new InsnList();
                    check.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/System", "getProperties", "()Ljava/util/Properties;", false));
                    check.add(new LdcInsnNode(CHECK_KEY));
                    check.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/util/Hashtable", "get", "(Ljava/lang/Object;)Ljava/lang/Object;", false));
                    check.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/util/function/Consumer"));
                    check.add(new VarInsnNode(Opcodes.ALOAD, 0));
                    check.add(new MethodInsnNode(Opcodes.INVOKEINTERFACE, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", true));
                    m.instructions.insert(i.getNext(), check);
                    checkSites++;
                }
            }
        }
        if (stepSites != 1 || checkSites != 1) {
            return Result.fail("expected 1 divisor guard and 1 divisor chain, found " + stepSites + " and " + checkSites);
        }
        ClassWriter cw = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        cn.accept(cw);
        return new Result(cw.toByteArray(), 2, null);
    }

    private static boolean isStepRate(AbstractInsnNode i) {
        if (i.getOpcode() != Opcodes.INVOKEVIRTUAL) return false;
        MethodInsnNode mi = (MethodInsnNode) i;
        return mi.owner.endsWith("$VertexBuffer") && mi.name.equals("stepRate") && mi.desc.equals("()I");
    }

    private static boolean callsSoon(AbstractInsnNode from, String owner, String name) {
        AbstractInsnNode i = from.getNext();
        for (int n = 0; i != null && n < 8; i = i.getNext(), n++) {
            if (i instanceof JumpInsnNode) return false;
            if (isCall(i, owner, name)) return true;
        }
        return false;
    }

    private static boolean isCall(AbstractInsnNode i, String owner, String name) {
        return i instanceof MethodInsnNode && ((MethodInsnNode) i).owner.equals(owner) && ((MethodInsnNode) i).name.equals(name);
    }

    private static boolean isLdc(AbstractInsnNode i, String value) {
        return i instanceof LdcInsnNode && value.equals(((LdcInsnNode) i).cst);
    }

    private static boolean isInit(AbstractInsnNode i, String owner, String desc) {
        return i instanceof MethodInsnNode && i.getOpcode() == Opcodes.INVOKESPECIAL && ((MethodInsnNode) i).owner.equals(owner)
                && ((MethodInsnNode) i).name.equals("<init>") && ((MethodInsnNode) i).desc.equals(desc);
    }

    /** Ближайший java.util.Set.of после from, если между ними нет другого Set.of. */
    private static MethodInsnNode nextSetOf(AbstractInsnNode from) {
        for (AbstractInsnNode i = from.getNext(); i != null; i = i.getNext()) {
            if (i instanceof MethodInsnNode && i.getOpcode() == Opcodes.INVOKESTATIC && ((MethodInsnNode) i).owner.equals("java/util/Set")
                    && ((MethodInsnNode) i).name.equals(SET_OF)) {
                return (MethodInsnNode) i;
            }
            if (i.getOpcode() == Opcodes.PUTSTATIC || i instanceof JumpInsnNode) return null;
        }
        return null;
    }

    /** Дескриптор Set.of(E, ..., E) на один аргумент короче; null для Set.of(E...). */
    static String dropOneArg(String desc) {
        Type[] args = Type.getArgumentTypes(desc);
        if (args.length == 0) return null;
        for (Type t : args) {
            if (!t.getDescriptor().equals("Ljava/lang/Object;")) return null;
        }
        StringBuilder sb = new StringBuilder("(");
        for (int k = 1; k < args.length; k++) sb.append("Ljava/lang/Object;");
        return sb.append(")Ljava/util/Set;").toString();
    }

    private static MethodNode method(ClassNode cn, String name, String desc) {
        for (MethodNode m : cn.methods) {
            if (m.name.equals(name) && m.desc.equals(desc)) return m;
        }
        return null;
    }

    private static byte[] readClass(ClassLoader loader, String name) {
        try (InputStream in = loader != null ? loader.getResourceAsStream(name + ".class")
                : ClassLoader.getSystemResourceAsStream(name + ".class")) {
            if (in == null) return null;
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toByteArray();
        } catch (Exception e) {
            return null;
        }
    }
}
