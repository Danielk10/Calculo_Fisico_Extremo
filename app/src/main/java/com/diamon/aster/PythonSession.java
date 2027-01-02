package com.diamon.aster;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Build;
import android.util.AtomicFile;
import java.io.BufferedInputStream;
import java.io.Closeable;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.RandomAccessFile;
import java.io.Reader;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.Consumer;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/** Ejecuta Python 3.11 + Code_Aster + Gmsh desde nativeLibraryDir (cumple W^X). */
final class PythonSession implements Closeable {
    private final ExecutorService commands = Executors.newSingleThreadExecutor();
    private final Context app;
    private final Consumer<String> output;
    private volatile Process process;
    private volatile boolean closed;
    private Writer input;

    PythonSession(Context context, Consumer<String> output) {
        this.app = context.getApplicationContext();
        this.output = output;
        commands.execute(this::start);
    }

    private String appStamp() {
        try {
            PackageInfo info = app.getPackageManager().getPackageInfo(app.getPackageName(), 0);
            long code = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                    ? info.getLongVersionCode()
                    : legacyVersionCode(info);
            return code + "-" + info.lastUpdateTime;
        } catch (PackageManager.NameNotFoundException e) {
            return "dev";
        }
    }

    @SuppressWarnings("deprecation")
    private static long legacyVersionCode(PackageInfo info) {
        return info.versionCode;
    }

    private File extractAssetFile(String assetName, File destDir) throws IOException {
        if (!destDir.isDirectory() && !destDir.mkdirs()) {
            throw new IOException("Cannot create " + destDir);
        }
        File target = new File(destDir, assetName);
        AtomicFile copy = new AtomicFile(target);
        try (InputStream in = app.getAssets().open("aster/" + assetName)) {
            FileOutputStream out = copy.startWrite();
            try {
                byte[] buffer = new byte[32768];
                for (int n; (n = in.read(buffer)) != -1; ) out.write(buffer, 0, n);
                copy.finishWrite(out);
            } catch (IOException e) {
                copy.failWrite(out);
                throw e;
            }
        }
        return target;
    }

    private void unzipAsset(String assetName, File destDir) throws IOException {
        if (!destDir.isDirectory() && !destDir.mkdirs()) {
            throw new IOException("Cannot create " + destDir);
        }
        String rootCanonical = destDir.getCanonicalPath() + File.separator;
        try (ZipInputStream zin = new ZipInputStream(
                new BufferedInputStream(app.getAssets().open("aster/" + assetName)))) {
            byte[] buffer = new byte[32768];
            for (ZipEntry entry; (entry = zin.getNextEntry()) != null; ) {
                if (entry.isDirectory()) continue;
                File outFile = new File(destDir, entry.getName());
                if (!outFile.getCanonicalPath().startsWith(rootCanonical)) {
                    throw new IOException("Invalid zip entry: " + entry.getName());
                }
                File parent = outFile.getParentFile();
                if (parent != null && !parent.isDirectory() && !parent.mkdirs()) {
                    throw new IOException("Cannot create " + parent);
                }
                try (FileOutputStream fout = new FileOutputStream(outFile)) {
                    for (int n; (n = zin.read(buffer)) != -1; ) fout.write(buffer, 0, n);
                }
            }
        }
    }

    private void ensureRuntimeExtracted(String arch, File runtimeDir, File asterDir) throws IOException {
        File stampFile = new File(runtimeDir, ".stamp-" + arch);
        String expected = appStamp();
        if (stampFile.isFile()) {
            String current = readShortText(stampFile);
            if (expected.equals(current)
                    && new File(runtimeDir, "python311.zip").isFile()
                    && new File(runtimeDir, "sysconfig_" + arch + ".zip").isFile()
                    && new File(asterDir, "site-packages/code_aster/__init__.py").isFile()
                    && new File(asterDir, "lib/elem.1").isFile()) {
                return;
            }
        }
        output.accept("Preparing Code_Aster runtime (" + arch + ")...\n");
        extractAssetFile("python311.zip", runtimeDir);
        extractAssetFile("sysconfig_" + arch + ".zip", runtimeDir);
        unzipAsset("aster_data.zip", asterDir);
        try (FileOutputStream fout = new FileOutputStream(stampFile)) {
            fout.write(expected.getBytes(StandardCharsets.UTF_8));
        }
    }

    private static String readShortText(File file) throws IOException {
        byte[] data = new byte[(int) Math.min(file.length(), 256)];
        try (InputStream in = new java.io.FileInputStream(file)) {
            int n = in.read(data);
            return n > 0 ? new String(data, 0, n, StandardCharsets.UTF_8).trim() : "";
        }
    }

    private static String abi(File executable) throws IOException {
        try (RandomAccessFile elf = new RandomAccessFile(executable, "r")) {
            elf.seek(18);
            int lo = elf.readUnsignedByte();
            int hi = elf.readUnsignedByte();
            int machine = lo | (hi << 8);
            switch (machine) {
                case 183: return "arm64-v8a";
                case 40: return "armeabi-v7a";
                case 62: return "x86_64";
                case 3: return "x86";
                case 243: return "riscv64";
                default: throw new IOException("Unsupported Python architecture: " + machine);
            }
        }
    }

    private void start() {
        try {
            File libs = new File(app.getApplicationInfo().nativeLibraryDir);
            File python = new File(libs, "libpython_bin.so");
            String arch = abi(python);
            File runtimeDir = new File(app.getFilesDir(), "runtime");
            File asterDir = new File(app.getFilesDir(), "aster");
            File working = new File(app.getFilesDir(), "models");
            File asterTmp = new File(app.getCacheDir(), "aster_tmp");
            if (!working.isDirectory() && !working.mkdirs()) throw new IOException("Cannot open models");
            if (!asterTmp.isDirectory() && !asterTmp.mkdirs()) throw new IOException("Cannot open cache");

            ensureRuntimeExtracted(arch, runtimeDir, asterDir);

            String pyPath = new File(runtimeDir, "python311.zip").getPath()
                    + ":" + new File(asterDir, "site-packages").getPath()
                    + ":" + new File(runtimeDir, "sysconfig_" + arch + ".zip").getPath();

            ProcessBuilder builder = new ProcessBuilder(
                    python.getAbsolutePath(),
                    "-q", "-i", "-u", "-B", "-s", "-c",
                    "import sys; sys.ps1=''; sys.ps2='... '; "
                            + "print('Python', sys.version.split()[0], 'ready · Code_Aster 17.6 + Gmsh 5.0')");
            builder.directory(working).redirectErrorStream(true);

            Map<String, String> env = builder.environment();
            env.put("HOME", working.getPath());
            env.put("TMPDIR", asterTmp.getPath());
            env.put("ASTER_TMPDIR", asterTmp.getPath());
            env.put("ANDROID_NATIVE_LIB_DIR", libs.getPath());
            env.put("LD_LIBRARY_PATH", libs.getPath());
            env.put("PYTHONHOME", runtimeDir.getPath());
            env.put("PYTHONPATH", pyPath);
            env.put("PYTHONUTF8", "1");
            env.put("ASTER_ELEMENTSDIR", new File(asterDir, "lib").getPath());
            env.put("ASTER_DATADIR", new File(asterDir, "share/aster").getPath());
            env.put("GMSH_BIN", new File(libs, "libgmsh_bin.so").getPath());
            env.put("MDUMP_BIN", new File(libs, "libmdump_bin.so").getPath());
            env.put("MFRONT_BIN", new File(libs, "libmfront_bin.so").getPath());
            env.put("DRAWEXE_BIN", new File(libs, "libDRAWEXE_bin.so").getPath());
            env.put("TCL_LIBRARY", new File(asterDir, "lib/tcl8.6").getPath());
            File casRoot = new File(asterDir, "share/opencascade");
            env.put("CASROOT", casRoot.getPath());
            env.put("CSF_OCCTResourcePath", new File(casRoot, "resources").getPath());
            String drawRes = new File(casRoot, "resources/DrawResources").getPath();
            env.put("DRAWHOME", drawRes);
            env.put("DRAWDEFAULT", new File(drawRes, "DrawDefault").getPath());
            env.put("CSF_DrawPluginDefaults", drawRes);
            env.put("CSF_DrawDefaults", drawRes);
            File vtkProj = new File(asterDir, "share/vtk-9.7/proj");
            if (vtkProj.isDirectory()) {
                env.put("PROJ_DATA", vtkProj.getPath());
                env.put("PROJ_LIB", vtkProj.getPath());
            }
            int ompThreads = Math.max(1, Math.min(4, Runtime.getRuntime().availableProcessors()));
            env.put("OMP_NUM_THREADS", Integer.toString(ompThreads));
            env.put("OPENBLAS_NUM_THREADS", "1");

            if (closed) return;
            Process child = builder.start();
            process = child;
            if (closed) {
                child.destroy();
                return;
            }
            input = new OutputStreamWriter(child.getOutputStream(), StandardCharsets.UTF_8);
            output.accept("ABI: " + arch + " · OMP_NUM_THREADS=" + ompThreads + "\n");
            new Thread(() -> read(child), "python-output").start();
        } catch (IOException e) {
            output.accept("Python startup failed: " + e.getMessage() + "\n");
        }
    }

    private void read(Process child) {
        try (Reader in = new InputStreamReader(child.getInputStream(), StandardCharsets.UTF_8)) {
            char[] buffer = new char[4096];
            for (int n; !closed && (n = in.read(buffer)) != -1; ) {
                output.accept(new String(buffer, 0, n));
            }
            if (!closed) output.accept("\nPython stopped. Tap Restart.\n");
        } catch (IOException e) {
            if (!closed) output.accept(e.getMessage() + "\n");
        }
    }

    void send(String line) {
        if (closed) return;
        commands.execute(() -> {
            try {
                if (input == null) throw new IOException("Python unavailable");
                input.write(line);
                input.write("\n");
                input.flush();
            } catch (IOException e) {
                if (!closed) output.accept(e.getMessage() + "\n");
            }
        });
    }

    @Override
    public void close() {
        closed = true;
        commands.shutdownNow();
        Process child = process;
        if (child != null) child.destroy();
    }
}
