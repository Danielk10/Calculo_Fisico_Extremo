package com.diamon.aster;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.StringReader;
import org.junit.Test;

public final class MeshTest {
    @Test
    public void exampleTrussHasExpectedEdges() {
        float[] lines = Mesh.example();
        assertEquals(6 * 15, lines.length);
    }

    @Test
    public void readsValidTetrahedronGmsh22Ascii() throws IOException {
        String msh = ""
                + "$MeshFormat\n"
                + "2.2 0 8\n"
                + "$EndMeshFormat\n"
                + "$Nodes\n"
                + "4\n"
                + "1 0 0 0\n"
                + "2 1 0 0\n"
                + "3 0 1 0\n"
                + "4 0 0 1\n"
                + "$EndNodes\n"
                + "$Elements\n"
                + "2\n"
                + "1 15 2 0 1 1\n"
                + "2 4 2 0 1 1 2 3 4\n"
                + "$EndElements\n";
        float[] lines = Mesh.read(new BufferedReader(new StringReader(msh)));
        // 1 tetrahedron = 6 edges = 12 vertices = 36 floats
        assertEquals(36, lines.length);
        for (float v : lines) {
            assertTrue(Float.isFinite(v));
            assertTrue(v >= -3.501f && v <= 3.501f);
        }
    }

    @Test
    public void rejectsUnsupportedMeshFormat() {
        String bad = "$MeshFormat\n4.1 0 8\n$EndMeshFormat\n";
        try {
            Mesh.read(new BufferedReader(new StringReader(bad)));
            fail("Expected IOException for Gmsh 4.1");
        } catch (IOException expected) {
            assertTrue(expected.getMessage().contains("Gmsh 2.2"));
        }
    }
}
