package com.dxlauncher.optimizer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

import org.junit.Test;

public class ConfigClasspathTest {
    /** Файл в том же виде, в каком его пишет iOS-лаунчер. */
    @Test
    public void classpathFromLauncherIsUsedByProbe() throws Exception {
        String own = new File(DxConfig.class.getProtectionDomain().getCodeSource().getLocation().toURI()).getAbsolutePath();
        File props = File.createTempFile("dxcfg", ".properties");
        Files.write(props.toPath(), ("patches=lazy_dfu\nbenchmark=true\noutputDir=/tmp/dx\nprofile=IOS\n"
                + "renderer=auto\nmainClass=net.minecraft.client.main.Main\nclasspath=/no/such.jar:" + own + "\n")
                .getBytes(StandardCharsets.UTF_8));
        DxConfig config = DxConfig.load(props.getAbsolutePath());
        assertEquals("/no/such.jar:" + own, config.classpath);
        assertTrue(new ClasspathProbe(config.classpath).hasClass("com/dxlauncher/optimizer/DxConfig"));
        assertTrue(config.enabled("lazy_dfu"));
        assertEquals("", DxConfig.load("patches=lazy_dfu").classpath);
        props.delete();
    }
}
