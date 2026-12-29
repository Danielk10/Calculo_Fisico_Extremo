package com.diamon.aster;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.StringTokenizer;

/** Gmsh 2.2 ASCII, elementos lineales. Convierte a pares de vértices para GL_LINES. */
final class Mesh {
    private static final int MAX_EDGES = 120000;
    private static final int[][] EDGES = {
        {},
        {0, 1},
        {0, 1, 1, 2, 2, 0},
        {0, 1, 1, 2, 2, 3, 3, 0},
        {0, 1, 1, 2, 2, 0, 0, 3, 1, 3, 2, 3},
        {0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6, 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7},
        {0, 1, 1, 2, 2, 0, 3, 4, 4, 5, 5, 3, 0, 3, 1, 4, 2, 5},
        {0, 1, 1, 2, 2, 3, 3, 0, 0, 4, 1, 4, 2, 4, 3, 4}
    };

    static float[] example() {
        float[] data = new float[6 * 15];
        int offset = 0;
        for (int i = -4; i < 4; i += 2) {
            float[] panel = {i, 0, 0, i + 2, 0, 0, i, 0, 0, i + 1, 2, 0, i + 1, 2, 0, i + 2, 0, 0};
            System.arraycopy(panel, 0, data, offset, panel.length);
            offset += panel.length;
            if (i < 2) {
                float[] top = {i + 1, 2, 0, i + 3, 2, 0};
                System.arraycopy(top, 0, data, offset, top.length);
                offset += top.length;
            }
        }
        return data;
    }

    static float[] read(File file) throws IOException {
        if (!file.isFile() || file.length() > 8 * 1024 * 1024) throw new IOException("Limit 8 MiB");
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                new FileInputStream(file), StandardCharsets.US_ASCII))) {
            return read(reader);
        }
    }

    private static String line(BufferedReader reader) throws IOException {
        String value = reader.readLine();
        if (value == null || value.length() > 4096) throw new IOException("Invalid mesh record");
        return value.trim();
    }

    static float[] read(BufferedReader reader) throws IOException {
        if (!line(reader).equals("$MeshFormat") || !line(reader).matches("2\\.2\\s+0\\s+8")
                || !line(reader).equals("$EndMeshFormat")) {
            throw new IOException("Expected Gmsh 2.2 ASCII");
        }
        while (!line(reader).equals("$Nodes")) {
            // Optional sections such as $PhysicalNames
        }
        int count = Integer.parseInt(line(reader));
        if (count < 2 || count > 60000) throw new IOException("Expected 2 to 60000 nodes");
        Map<Integer, double[]> nodes = new HashMap<>();
        double[] min = {Double.MAX_VALUE, Double.MAX_VALUE, Double.MAX_VALUE};
        double[] max = {-Double.MAX_VALUE, -Double.MAX_VALUE, -Double.MAX_VALUE};
        for (int i = 0; i < count; i++) {
            StringTokenizer tokens = new StringTokenizer(line(reader));
            if (tokens.countTokens() != 4) throw new IOException("Invalid node");
            int id = Integer.parseInt(tokens.nextToken());
            double[] point = new double[3];
            if (nodes.put(id, point) != null) throw new IOException("Duplicate node");
            for (int j = 0; j < 3; j++) {
                point[j] = Double.parseDouble(tokens.nextToken());
                if (!Double.isFinite(point[j])) throw new IOException("Invalid coordinate");
                min[j] = Math.min(min[j], point[j]);
                max[j] = Math.max(max[j], point[j]);
            }
        }
        double span = Math.max(max[0] - min[0], Math.max(max[1] - min[1], max[2] - min[2]));
        if (!Double.isFinite(span) || span == 0) throw new IOException("Invalid extent");
        if (!line(reader).equals("$EndNodes")) throw new IOException("Invalid node count");
        while (!line(reader).equals("$Elements")) {
            // Skip optional sections
        }
        int elements = Integer.parseInt(line(reader));
        if (elements < 1 || elements > MAX_EDGES) throw new IOException("Invalid element count");
        float[] out = new float[MAX_EDGES * 6];
        int pos = 0;
        for (int i = 0; i < elements; i++) {
            StringTokenizer tokens = new StringTokenizer(line(reader));
            if (tokens.countTokens() < 4) throw new IOException("Invalid element");
            tokens.nextToken();
            int type = Integer.parseInt(tokens.nextToken());
            int tags = Integer.parseInt(tokens.nextToken());
            if (tags < 0 || tags >= tokens.countTokens()) throw new IOException("Invalid tags");
            if (type == 15) continue;
            if (type < 1 || type >= EDGES.length) throw new IOException("Unsupported element " + type);
            for (int j = 0; j < tags; j++) tokens.nextToken();
            int[] ids = new int[tokens.countTokens()];
            for (int j = 0; j < ids.length; j++) ids[j] = Integer.parseInt(tokens.nextToken());
            for (int index : EDGES[type]) {
                if (index >= ids.length || !nodes.containsKey(ids[index])) {
                    throw new IOException("Missing node");
                }
                if (pos == out.length) throw new IOException("Too many edges");
                double[] point = nodes.get(ids[index]);
                for (int j = 0; j < 3; j++) {
                    out[pos++] = (float) (((point[j] - min[j]) / span - 0.5) * 7.0);
                }
            }
        }
        if (pos == 0 || !line(reader).equals("$EndElements")) {
            throw new IOException("Invalid element count");
        }
        return Arrays.copyOf(out, pos);
    }
}
