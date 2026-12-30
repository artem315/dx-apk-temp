package com.dxlauncher.optimizer.shader;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Делает GLSL фрагментных шейдеров совместимым со строгими мобильными компиляторами.
 *
 * <p>Десктопные драйверы (особенно NVIDIA) разрешают записывать во входные переменные фрагментного шейдера
 * ({@code varying}/{@code in}) и в {@code uniform}. По спецификации это ошибка, и Mali/Adreno её не прощают:
 * «S0027: Operand is not an lvalue». Многие шейдерпаки OptiFine делают так, например {@code texcoord = ...}
 * в composite.fsh.
 *
 * <p>Исправление: такая переменная переименовывается во «входную» копию {@code dx_in_NAME}, объявляется
 * обычная глобальная {@code NAME}, а в начало {@code main()} добавляется {@code NAME = dx_in_NAME;}. Смысл
 * шейдера не меняется: код по-прежнему читает исходное значение и может его перезаписывать.
 * Директивы #if/#ifdef вокруг объявления повторяются вокруг вставленного присваивания.
 */
public final class GlslFixer {
    public static final class Result {
        public final String source;
        public final List<String> fixedNames;

        Result(String source, List<String> fixedNames) {
            this.source = source;
            this.fixedNames = fixedNames;
        }

        public boolean changed() {
            return !fixedNames.isEmpty();
        }
    }

    private static final Pattern DECL = Pattern.compile(
            "^(\\s*)((?:(?:flat|smooth|noperspective|centroid|invariant|highp|mediump|lowp)\\s+)*)"
                    + "(varying|in|uniform)\\s+((?:(?:highp|mediump|lowp)\\s+)?)(\\w+)\\s+([^;(){}=]+);\\s*$");
    private static final Pattern MAIN = Pattern.compile("\\bvoid\\s+main\\s*\\(\\s*(?:void)?\\s*\\)\\s*\\{");
    private static final Pattern VAR = Pattern.compile("^\\s*(\\w+)\\s*(\\[\\s*([^\\]]*)\\])?\\s*$");

    private GlslFixer() {
    }

    /** Похоже ли на фрагментный шейдер (тип из glCreateShader мы не знаем, поэтому определяем по коду). */
    public static boolean looksLikeFragment(String code) {
        if (code.contains("gl_Position") || code.contains("EmitVertex") || code.contains("gl_TessLevel")) return false;
        return code.contains("gl_FragColor") || code.contains("gl_FragData") || code.contains("gl_FragDepth")
                || code.contains("discard") || Pattern.compile("\\bout\\s+(?:\\w+\\s+)*vec4\\b").matcher(code).find();
    }

    public static Result fix(String original) {
        List<String> none = new ArrayList<>();
        String code = stripComments(original);
        if (!looksLikeFragment(code)) return new Result(original, none);

        String[] lines = code.split("\n", -1);
        List<Frame> stack = new ArrayList<>();
        // Объявления-кандидаты: строка, имя, тип, точность, массив, условие препроцессора
        List<Decl> decls = new ArrayList<>();
        int depth = 0;
        for (int i = 0; i < lines.length; i++) {
            String line = lines[i];
            String trimmed = line.trim();
            if (trimmed.startsWith("#")) {
                trackDirective(stack, trimmed);
                continue;
            }
            if (depth == 0) {
                Matcher m = DECL.matcher(line);
                if (m.matches()) {
                    for (String part : m.group(6).split(",")) {
                        Matcher v = VAR.matcher(part);
                        if (!v.matches()) continue;
                        decls.add(new Decl(i, m.group(1), m.group(2), m.group(3), m.group(4), m.group(5),
                                v.group(1), v.group(3), copyStack(stack)));
                    }
                }
            }
            for (int c = 0; c < line.length(); c++) {
                char ch = line.charAt(c);
                if (ch == '{') depth++;
                else if (ch == '}') depth = Math.max(0, depth - 1);
            }
        }

        Map<Integer, List<Decl>> fixesByLine = new LinkedHashMap<>();
        List<String> fixed = new ArrayList<>();
        for (Decl d : decls) {
            if (!isWrittenGlobal(code, d.name)) continue;
            fixesByLine.computeIfAbsent(d.line, k -> new ArrayList<>()).add(d);
            fixed.add(d.name);
        }
        if (fixed.isEmpty()) return new Result(original, none);

        StringBuilder init = new StringBuilder();
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < lines.length; i++) {
            List<Decl> lineFixes = fixesByLine.get(i);
            if (lineFixes == null) {
                out.append(lines[i]);
            } else {
                out.append(rewriteDeclaration(lines[i], lineFixes));
                for (Decl d : lineFixes) init.append(initStatement(d));
            }
            if (i < lines.length - 1) out.append('\n');
        }

        String result = out.toString();
        Matcher main = MAIN.matcher(result);
        StringBuilder withInit = new StringBuilder();
        int last = 0;
        boolean anyMain = false;
        while (main.find()) {
            anyMain = true;
            withInit.append(result, last, main.end()).append('\n').append(init);
            last = main.end();
        }
        if (!anyMain) return new Result(original, none);
        withInit.append(result.substring(last));
        return new Result(withInit.toString(), fixed);
    }

    private static String rewriteDeclaration(String line, List<Decl> fixes) {
        Matcher m = DECL.matcher(line);
        if (!m.matches()) return line;
        StringBuilder keep = new StringBuilder();
        for (String part : m.group(6).split(",")) {
            Matcher v = VAR.matcher(part);
            String name = v.matches() ? v.group(1) : null;
            boolean isFixed = false;
            for (Decl d : fixes) if (d.name.equals(name)) isFixed = true;
            if (!isFixed) {
                if (keep.length() > 0) keep.append(", ");
                keep.append(part.trim());
            }
        }
        StringBuilder sb = new StringBuilder();
        String head = m.group(1) + m.group(2) + m.group(3) + " " + m.group(4) + m.group(5) + " ";
        if (keep.length() > 0) sb.append(head).append(keep).append(";");
        for (Decl d : fixes) {
            String arr = d.arraySize == null ? "" : "[" + d.arraySize + "]";
            if (sb.length() > 0) sb.append(' ');
            sb.append(head).append("dx_in_").append(d.name).append(arr).append("; ")
                    .append(d.precision).append(d.type).append(' ').append(d.name).append(arr).append(';');
        }
        return sb.toString();
    }

    private static String initStatement(Decl d) {
        StringBuilder sb = new StringBuilder();
        for (Frame f : d.conditions) {
            for (String directive : f.directives) sb.append(directive).append('\n');
        }
        if (d.arraySize == null) {
            sb.append(d.name).append(" = dx_in_").append(d.name).append(";\n");
        } else {
            // GLSL ES 1.00 не умеет присваивать массивы целиком.
            sb.append("for (int dx_i = 0; dx_i < ").append(d.arraySize).append("; dx_i++) ")
                    .append(d.name).append("[dx_i] = dx_in_").append(d.name).append("[dx_i];\n");
        }
        for (int i = 0; i < d.conditions.size(); i++) sb.append("#endif\n");
        return sb.toString();
    }

    /** Есть ли запись: присваивание (=, +=, ...), инкремент/декремент, в том числе в компоненту или элемент. */
    static boolean isWritten(String code, String name) {
        return !writes(code, name).isEmpty();
    }

    /**
     * Есть ли запись именно в глобальную переменную: записи внутри функции, где это имя объявлено заново
     * (параметром или локальной переменной), относятся к локальной переменной, и менять шейдер не нужно.
     */
    static boolean isWrittenGlobal(String code, String name) {
        for (int pos : writes(code, name)) {
            int[] fn = enclosingFunction(code, pos);
            // Сама запись может быть объявлением с инициализатором («vec3 name = ...»), поэтому берём и её.
            int end = code.indexOf(';', pos);
            end = end < 0 || (fn != null && end > fn[1]) ? (fn != null ? fn[1] : code.length()) : end + 1;
            if (fn == null || !redeclared(code.substring(fn[0], end), name)) return true;
        }
        return false;
    }

    private static List<Integer> writes(String code, String name) {
        String n = Pattern.quote(name);
        Pattern assign = Pattern.compile("(?<![\\w.])" + n + "\\s*(?:\\[[^\\]]*\\])?\\s*(?:\\.\\s*\\w+)?\\s*(?:[-+*/%&|^]|<<|>>)?=(?!=)");
        Pattern incDec = Pattern.compile("(?:\\+\\+|--)\\s*" + n + "\\b|(?<![\\w.])" + n + "\\s*(?:\\[[^\\]]*\\])?\\s*(?:\\.\\s*\\w+)?\\s*(?:\\+\\+|--)");
        // Объявление самой переменной содержит '=' только у uniform с инициализатором — их DECL не ловит.
        List<Integer> out = new ArrayList<>();
        Matcher a = assign.matcher(code);
        while (a.find()) out.add(a.start());
        Matcher i = incDec.matcher(code);
        while (i.find()) out.add(i.start());
        return out;
    }

    private static final String TYPES = "(?:float|int|uint|bool|double|[biud]?vec[234]|d?mat[234](?:x[234])?)";

    /** Объявлено ли имя в куске функции: параметр или локальная переменная встроенного типа GLSL. */
    private static boolean redeclared(String functionPart, String name) {
        Pattern decl = Pattern.compile("(?<![\\w.])(?:(?:const|in|out|inout|highp|mediump|lowp)\\s+)*" + TYPES
                + "\\s+(?:\\w+\\s*(?:\\[[^\\]]*\\])?\\s*(?:=[^,;()]*)?,\\s*)*" + Pattern.quote(name) + "\\s*(?:\\[[^\\]]*\\])?\\s*[=;,)\\[]");
        return decl.matcher(functionPart).find();
    }

    /** Начало заголовка и конец тела функции верхнего уровня, внутри которой стоит pos, или null. */
    private static int[] enclosingFunction(String code, int pos) {
        int depth = 0;
        int open = -1;
        for (int c = 0; c < code.length(); c++) {
            char ch = code.charAt(c);
            if (ch == '{') {
                if (depth == 0) open = c;
                depth++;
            } else if (ch == '}') {
                depth = Math.max(0, depth - 1);
                if (depth == 0 && open >= 0) {
                    if (open < pos && pos < c) {
                        int header = code.lastIndexOf(';', open);
                        int prevBlock = code.lastIndexOf('}', open);
                        int start = Math.max(header, prevBlock) + 1;
                        return new int[]{Math.max(0, start), c};
                    }
                    open = -1;
                }
            }
        }
        return null;
    }

    private static void trackDirective(List<Frame> stack, String directive) {
        String d = directive.replaceAll("^#\\s*", "#");
        if (d.startsWith("#if")) {
            Frame f = new Frame();
            f.directives.add(directive);
            stack.add(f);
        } else if ((d.startsWith("#elif") || d.startsWith("#else")) && !stack.isEmpty()) {
            stack.get(stack.size() - 1).directives.add(directive);
        } else if (d.startsWith("#endif") && !stack.isEmpty()) {
            stack.remove(stack.size() - 1);
        }
    }

    private static List<Frame> copyStack(List<Frame> stack) {
        List<Frame> copy = new ArrayList<>();
        for (Frame f : stack) {
            Frame c = new Frame();
            c.directives.addAll(f.directives);
            copy.add(c);
        }
        return copy;
    }

    /** Убирает комментарии, сохраняя переводы строк (номера строк в ошибках компилятора не съезжают). */
    public static String stripComments(String src) {
        StringBuilder sb = new StringBuilder(src.length());
        int i = 0;
        int n = src.length();
        while (i < n) {
            char c = src.charAt(i);
            if (c == '/' && i + 1 < n && src.charAt(i + 1) == '/') {
                while (i < n && src.charAt(i) != '\n') i++;
            } else if (c == '/' && i + 1 < n && src.charAt(i + 1) == '*') {
                i += 2;
                while (i < n && !(src.charAt(i) == '*' && i + 1 < n && src.charAt(i + 1) == '/')) {
                    if (src.charAt(i) == '\n') sb.append('\n');
                    i++;
                }
                i += 2;
                sb.append(' ');
            } else {
                sb.append(c);
                i++;
            }
        }
        return sb.toString();
    }

    private static final class Frame {
        final List<String> directives = new ArrayList<>();
    }

    private static final class Decl {
        final int line;
        final String indent;
        final String qualifiers;
        final String storage;
        final String precision;
        final String type;
        final String name;
        final String arraySize;
        final List<Frame> conditions;

        Decl(int line, String indent, String qualifiers, String storage, String precision, String type,
             String name, String arraySize, List<Frame> conditions) {
            this.line = line;
            this.indent = indent;
            this.qualifiers = qualifiers;
            this.storage = storage;
            this.precision = precision;
            this.type = type;
            this.name = name;
            this.arraySize = arraySize;
            this.conditions = conditions;
        }
    }
}
