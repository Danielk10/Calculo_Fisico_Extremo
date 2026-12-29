package com.diamon.aster;

import android.app.Activity;
import android.app.ActivityManager;
import android.graphics.Insets;
import android.os.Build;
import android.os.Bundle;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import com.diamon.aster.renderer.StructuralGLSurfaceView;
import com.diamon.aster.terminal.PythonTerminalView;
import java.io.File;
import java.io.IOException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    private PythonTerminalView terminal;
    private StructuralGLSurfaceView viewer;
    private PythonSession python;
    private final ExecutorService files = Executors.newSingleThreadExecutor();

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Insets bars = insets.getInsets(WindowInsets.Type.systemBars());
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            } else {
                applyLegacyInsets(v, insets);
            }
            return insets;
        });

        LinearLayout bar = new LinearLayout(this);
        TextView title = new TextView(this);
        title.setText(R.string.app_name);
        title.setTextSize(18);
        title.setTextColor(0xfff4f8ff);
        title.setPadding(24, 0, 0, 0);
        bar.addView(title, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));

        Button demo = new Button(this);
        demo.setText(R.string.btn_demo);
        demo.setOnClickListener(v -> runDemo());
        bar.addView(demo);

        Button display = new Button(this);
        display.setText(R.string.btn_view);
        display.setOnClickListener(v -> openMesh());
        bar.addView(display);

        Button restart = new Button(this);
        restart.setText(R.string.btn_restart);
        restart.setOnClickListener(v -> restartPython());
        bar.addView(restart);

        root.addView(bar);

        ActivityManager manager = getSystemService(ActivityManager.class);
        if (manager != null && manager.getDeviceConfigurationInfo().reqGlEsVersion >= 0x30000) {
            viewer = new StructuralGLSurfaceView(this);
            root.addView(viewer, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 2));
        } else {
            display.setEnabled(false);
        }

        terminal = new PythonTerminalView(this);
        terminal.command = line -> {
            if (python != null) python.send(line);
        };
        root.addView(terminal, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 3));
        setContentView(root);
        restartPython();
        if (viewer != null) openMesh();
    }

    @SuppressWarnings("deprecation")
    private static void applyLegacyInsets(android.view.View v, WindowInsets insets) {
        v.setPadding(
                insets.getSystemWindowInsetLeft(),
                insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(),
                insets.getSystemWindowInsetBottom());
    }

    private void restartPython() {
        if (python != null) python.close();
        terminal.append("Aster FEA Studio · Code_Aster 17.6 + Gmsh 5.0 (OCCT 8.0) + MED 6.0\n");
        terminal.append("Write a Gmsh 2.2 ASCII mesh to model.msh and tap View, or tap Demo.\n");
        python = new PythonSession(this, terminal::append);
    }

    private void runDemo() {
        if (python == null) return;
        String cmd = "import os, subprocess; "
                + "open('cube.geo','w').write("
                + "'SetFactory(\"OpenCASCADE\"); Box(1)={0,0,0,1,1,1}; "
                + "Mesh.CharacteristicLengthMax=0.45; Mesh.MshFileVersion=2.2;'); "
                + "subprocess.check_call([os.environ['GMSH_BIN'],'-3','-format','msh2','cube.geo','-o','model.msh']); "
                + "import numpy as np, med.medlibrary as ml; "
                + "print('Demo mesh ready: model.msh | NumPy', np.__version__, '| MED', ml.MEDlibraryStrVersion())";
        terminal.append(">>> [Demo] Gmsh 5.0 OCCT mesh -> model.msh\n");
        python.send(cmd);
    }

    private void openMesh() {
        if (viewer == null) return;
        File file = new File(getFilesDir(), "models/model.msh");
        files.execute(() -> {
            try {
                boolean example = !file.exists();
                float[] mesh = example ? Mesh.example() : Mesh.read(file);
                runOnUiThread(() -> {
                    if (isDestroyed()) return;
                    viewer.queueEvent(() -> viewer.getStructuralRenderer().setMesh(mesh));
                    viewer.requestRender();
                    terminal.append((example ? "Example truss" : "model.msh")
                            + " · " + mesh.length / 6 + " edges\n");
                });
            } catch (IOException | IllegalArgumentException e) {
                runOnUiThread(() -> Toast.makeText(this,
                        "Cannot read model.msh. " + e.getMessage(), Toast.LENGTH_LONG).show());
            }
        });
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (viewer != null) viewer.onResume();
    }

    @Override
    protected void onPause() {
        super.onPause();
        if (viewer != null) viewer.onPause();
    }

    @Override
    protected void onDestroy() {
        files.shutdownNow();
        if (python != null) python.close();
        super.onDestroy();
    }
}
