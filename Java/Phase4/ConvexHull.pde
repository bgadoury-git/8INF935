// ==========================================
// ConvexHull
// ------------------------------------------
// Local-space 3D convex hull (center of mass = origin), built from supporting
// planes with a planar fallback (e.g. TriangleBody) and merged coplanar faces.
// Supports asymmetric polyhedron / convex-hull SAT (face normals + edge cross products).
// ==========================================

class HullFace {
    int[]    vertexIndices;   // CCW winding viewed from outside
    Vector3D normal;          // unit outward normal (local space)
    float    planeOffset;     // normal · v0

    HullFace(int[] vertexIndices, Vector3D normal, float planeOffset) {
        this.vertexIndices = vertexIndices;
        this.normal        = normal;
        this.planeOffset   = planeOffset;
    }
}

class HullEdge {
    int      v0, v1;
    Vector3D dir;             // unit direction from v0 to v1 (local space)

    HullEdge(int v0, int v1, Vector3D dir) {
        this.v0  = v0;
        this.v1  = v1;
        this.dir = dir;
    }
}

class ConvexHull {
    RigidBody body;
    ArrayList<Point3D>  vertices          = new ArrayList<Point3D>();
    ArrayList<HullFace> faces             = new ArrayList<HullFace>();
    ArrayList<HullEdge> edges             = new ArrayList<HullEdge>();
    ArrayList<Vector3D> uniqueFaceNormals = new ArrayList<Vector3D>();
    ArrayList<Vector3D> uniqueEdgeDirs    = new ArrayList<Vector3D>();

    Point3D localBoundingCenter = new Point3D();
    float   boundingRadius      = 0.0f;
    boolean isPlanar            = false;

    ConvexHull(RigidBody body, ArrayList<Point3D> localPoints) {
        this.body = body;
        buildFromPoints(localPoints);
    }

    BoundingSphere getWorldBoundingSphere() {
        Point3D center = body.getRotationMatrix().transform(localBoundingCenter);
        return new BoundingSphere(center, boundingRadius);
    }

    // Project all hull vertices onto a local unit axis -> [min, max]
    void projectLocal(Vector3D localAxis, float[] outMinMax) {
        float ax = localAxis.getX(), ay = localAxis.getY(), az = localAxis.getZ();
        float mn = Float.MAX_VALUE;
        float mx = -Float.MAX_VALUE;
        for (int i = 0; i < vertices.size(); i++) {
            Point3D v = vertices.get(i);
            float d = ax * v.getX() + ay * v.getY() + az * v.getZ();
            if (d < mn) mn = d;
            if (d > mx) mx = d;
        }
        outMinMax[0] = mn;
        outMinMax[1] = mx;
    }

    // Face whose local normal has the largest dot product with localDir
    int findBestFaceLocal(Vector3D localDir) {
        int best = 0;
        float bestDot = -Float.MAX_VALUE;
        for (int i = 0; i < faces.size(); i++) {
            float d = faces.get(i).normal.dot(localDir);
            if (d > bestDot) {
                bestDot = d;
                best = i;
            }
        }
        return best;
    }

    ArrayList<Point3D> getFaceVerticesWorld(int faceIdx, Matrix4 transform) {
        HullFace f = faces.get(faceIdx);
        ArrayList<Point3D> out = new ArrayList<Point3D>(f.vertexIndices.length);
        for (int idx : f.vertexIndices) {
            out.add(transform.transform(vertices.get(idx)));
        }
        return out;
    }

    void drawWireframe(Matrix4 transform) {
        pushMatrix();
        applyMatrix(transform.toPMatrix3D());
        noFill();
        stroke(120, 230, 255, 160);
        strokeWeight(1.3f);
        for (HullEdge e : edges) {
            Point3D a = vertices.get(e.v0);
            Point3D b = vertices.get(e.v1);
            line(a.getX(), a.getY(), a.getZ(), b.getX(), b.getY(), b.getZ());
        }
        popMatrix();
    }

    // ==========================================
    // Hull construction
    // ==========================================
    void buildFromPoints(ArrayList<Point3D> rawPoints) {
        vertices.clear();
        faces.clear();
        edges.clear();
        uniqueFaceNormals.clear();
        uniqueEdgeDirs.clear();
        isPlanar = false;

        if (rawPoints == null || rawPoints.isEmpty()) {
            buildFallbackBox(new Point3D(), 1.0f);
            return;
        }

        // Compute scale & deduplicate close points
        float minX = Float.MAX_VALUE, maxX = -Float.MAX_VALUE;
        float minY = Float.MAX_VALUE, maxY = -Float.MAX_VALUE;
        float minZ = Float.MAX_VALUE, maxZ = -Float.MAX_VALUE;
        for (Point3D p : rawPoints) {
            minX = Math.min(minX, p.getX()); maxX = Math.max(maxX, p.getX());
            minY = Math.min(minY, p.getY()); maxY = Math.max(maxY, p.getY());
            minZ = Math.min(minZ, p.getZ()); maxZ = Math.max(maxZ, p.getZ());
        }
        float scale = Math.max(1.0f, (maxX - minX) + (maxY - minY) + (maxZ - minZ));
        float dedupEpsSq = (1e-4f * scale) * (1e-4f * scale);
        float planeEps   = 1e-4f * scale;

        ArrayList<Point3D> pts = new ArrayList<Point3D>();
        for (Point3D p : rawPoints) {
            boolean dup = false;
            for (Point3D q : pts) {
                if (p.distanceSquaredTo(q) <= dedupEpsSq) { dup = true; break; }
            }
            if (!dup) pts.add(new Point3D(p.getX(), p.getY(), p.getZ()));
        }

        if (pts.size() < 3) {
            Point3D c = pts.get(0);
            buildFallbackBox(c, 1.0f);
            return;
        }

        // Find a basis plane and reject degenerate point clouds.
        int[] ext = new int[6];
        for (int i = 1; i < pts.size(); i++) {
            Point3D p = pts.get(i);
            if (p.getX() < pts.get(ext[0]).getX()) ext[0] = i;
            if (p.getX() > pts.get(ext[1]).getX()) ext[1] = i;
            if (p.getY() < pts.get(ext[2]).getY()) ext[2] = i;
            if (p.getY() > pts.get(ext[3]).getY()) ext[3] = i;
            if (p.getZ() < pts.get(ext[4]).getZ()) ext[4] = i;
            if (p.getZ() > pts.get(ext[5]).getZ()) ext[5] = i;
        }

        int i0 = ext[0], i1 = ext[1];
        float bestDistSq = -1.0f;
        for (int a = 0; a < 6; a++) {
            for (int b = a + 1; b < 6; b++) {
                float dSq = pts.get(ext[a]).distanceSquaredTo(pts.get(ext[b]));
                if (dSq > bestDistSq) {
                    bestDistSq = dSq;
                    i0 = ext[a];
                    i1 = ext[b];
                }
            }
        }

        if (bestDistSq < dedupEpsSq) {
            buildFallbackBox(pts.get(0), 1.0f);
            return;
        }

        Vector3D lineDir = pts.get(i1).sub(pts.get(i0)).normalized();
        int i2 = -1;
        float maxLineDistSq = -1.0f;
        for (int i = 0; i < pts.size(); i++) {
            if (i == i0 || i == i1) continue;
            Vector3D v = pts.get(i).sub(pts.get(i0));
            Vector3D perp = v.sub(lineDir.mult(v.dot(lineDir)));
            float dSq = perp.lengthSquared();
            if (dSq > maxLineDistSq) {
                maxLineDistSq = dSq;
                i2 = i;
            }
        }

        if (i2 < 0 || maxLineDistSq < dedupEpsSq) {
            buildFallbackBox(pts.get(0), 1.0f);
            return;
        }

        Vector3D triNormal = pts.get(i1).sub(pts.get(i0)).cross(pts.get(i2).sub(pts.get(i0))).normalized();
        int i3 = -1;
        float maxPlaneDist = -1.0f;
        for (int i = 0; i < pts.size(); i++) {
            if (i == i0 || i == i1 || i == i2) continue;
            float d = Math.abs(triNormal.dot(pts.get(i).sub(pts.get(i0))));
            if (d > maxPlaneDist) {
                maxPlaneDist = d;
                i3 = i;
            }
        }

        if (i3 < 0 || maxPlaneDist < planeEps) {
            buildPlanarHull(pts, pts.get(i0), triNormal);
            return;
        }

        buildHull3D(pts, planeEps);
    }

    private void buildHull3D(ArrayList<Point3D> pts, float planeEps) {
        ArrayList<Vector3D> normals = new ArrayList<Vector3D>();
        ArrayList<Float> offsets = new ArrayList<Float>();
        ArrayList<ArrayList<Integer>> polygons = new ArrayList<ArrayList<Integer>>();

        for (int i = 0; i < pts.size() - 2; i++) {
            for (int j = i + 1; j < pts.size() - 1; j++) {
                for (int k = j + 1; k < pts.size(); k++) {
                    Vector3D normal = pts.get(j).sub(pts.get(i)).cross(pts.get(k).sub(pts.get(i)));
                    if (normal.lengthSquared() < planeEps * planeEps) continue;
                    normal.normalize();
                    float offset = normal.dot(new Vector3D(
                        pts.get(i).getX(), pts.get(i).getY(), pts.get(i).getZ()));

                    float min = Float.MAX_VALUE;
                    float max = -Float.MAX_VALUE;
                    for (Point3D p : pts) {
                        float d = normal.dot(new Vector3D(p.getX(), p.getY(), p.getZ())) - offset;
                        min = Math.min(min, d);
                        max = Math.max(max, d);
                    }

                    if (max <= planeEps) {
                        addSupportingFace(pts, normal, offset, planeEps, normals, offsets, polygons);
                    } else if (min >= -planeEps) {
                        addSupportingFace(pts, normal.negate(), -offset, planeEps, normals, offsets, polygons);
                    }
                }
            }
        }

        int[] remap = new int[pts.size()];
        java.util.Arrays.fill(remap, -1);
        for (int f = 0; f < polygons.size(); f++) {
            ArrayList<Integer> polygon = polygons.get(f);
            int[] compacted = new int[polygon.size()];
            for (int i = 0; i < polygon.size(); i++) {
                int original = polygon.get(i);
                if (remap[original] < 0) {
                    remap[original] = vertices.size();
                    vertices.add(pts.get(original));
                }
                compacted[i] = remap[original];
            }
            faces.add(new HullFace(compacted, normals.get(f), offsets.get(f)));
        }
        buildEdgesAxesAndBounds();
    }

    private void addSupportingFace(ArrayList<Point3D> pts, Vector3D normal, float offset, float eps,
                                   ArrayList<Vector3D> normals, ArrayList<Float> offsets,
                                   ArrayList<ArrayList<Integer>> polygons) {
        for (int i = 0; i < normals.size(); i++) {
            if (normals.get(i).dot(normal) > 1.0f - 1e-4f
                && Math.abs(offsets.get(i) - offset) <= 2.0f * eps) {
                return;
            }
        }

        final ArrayList<Float> uCoords = new ArrayList<Float>();
        final ArrayList<Float> vCoords = new ArrayList<Float>();
        ArrayList<Integer> polygon = new ArrayList<Integer>();
        float cx = 0, cy = 0, cz = 0;
        for (int i = 0; i < pts.size(); i++) {
            Point3D p = pts.get(i);
            float distance = normal.dot(new Vector3D(p.getX(), p.getY(), p.getZ())) - offset;
            if (Math.abs(distance) <= eps) {
                polygon.add(i);
                cx += p.getX();
                cy += p.getY();
                cz += p.getZ();
            }
        }
        if (polygon.size() < 3) return;

        Point3D center = new Point3D(cx / polygon.size(), cy / polygon.size(), cz / polygon.size());
        Vector3D u = pts.get(polygon.get(0)).sub(center).normalized();
        Vector3D v = normal.cross(u).normalized();
        for (int idx : polygon) {
            Vector3D delta = pts.get(idx).sub(center);
            uCoords.add(delta.dot(u));
            vCoords.add(delta.dot(v));
        }

        final ArrayList<Integer> ordered = new ArrayList<Integer>(polygon);
        java.util.Collections.sort(ordered, new java.util.Comparator<Integer>() {
            public int compare(Integer a, Integer b) {
                int ia = polygon.indexOf(a);
                int ib = polygon.indexOf(b);
                return Float.compare(
                    (float) Math.atan2(vCoords.get(ia), uCoords.get(ia)),
                    (float) Math.atan2(vCoords.get(ib), uCoords.get(ib)));
            }
        });

        normals.add(normal);
        offsets.add(offset);
        polygons.add(ordered);
    }

    // 2D convex hull in the triangle's plane (Andrew's monotone chain)
    private void buildPlanarHull(ArrayList<Point3D> pts, Point3D origin, Vector3D planeNormal) {
        isPlanar = true;
        Vector3D n = planeNormal.normalized();
        Vector3D tmp = (Math.abs(n.getX()) < 0.9f) ? new Vector3D(1, 0, 0) : new Vector3D(0, 1, 0);
        final Vector3D uAxis = n.cross(tmp).normalized();
        final Vector3D vAxis = n.cross(uAxis).normalized();

        final float[] uCoords = new float[pts.size()];
        final float[] vCoords = new float[pts.size()];
        Integer[] order = new Integer[pts.size()];
        for (int i = 0; i < pts.size(); i++) {
            Vector3D d = pts.get(i).sub(origin);
            uCoords[i] = d.dot(uAxis);
            vCoords[i] = d.dot(vAxis);
            order[i] = i;
        }

        java.util.Arrays.sort(order, new java.util.Comparator<Integer>() {
            public int compare(Integer a, Integer b) {
                if (uCoords[a] < uCoords[b]) return -1;
                if (uCoords[a] > uCoords[b]) return 1;
                return Float.compare(vCoords[a], vCoords[b]);
            }
        });

        ArrayList<Integer> hullIdx = new ArrayList<Integer>();
        // Lower hull
        for (int idx : order) {
            while (hullIdx.size() >= 2) {
                int a = hullIdx.get(hullIdx.size() - 2);
                int b = hullIdx.get(hullIdx.size() - 1);
                float cross = (uCoords[b] - uCoords[a]) * (vCoords[idx] - vCoords[a])
                            - (vCoords[b] - vCoords[a]) * (uCoords[idx] - uCoords[a]);
                if (cross <= 1e-6f) hullIdx.remove(hullIdx.size() - 1);
                else break;
            }
            hullIdx.add(idx);
        }
        // Upper hull
        int lowerSize = hullIdx.size() + 1;
        for (int k = order.length - 2; k >= 0; k--) {
            int idx = order[k];
            while (hullIdx.size() >= lowerSize) {
                int a = hullIdx.get(hullIdx.size() - 2);
                int b = hullIdx.get(hullIdx.size() - 1);
                float cross = (uCoords[b] - uCoords[a]) * (vCoords[idx] - vCoords[a])
                            - (vCoords[b] - vCoords[a]) * (uCoords[idx] - uCoords[a]);
                if (cross <= 1e-6f) hullIdx.remove(hullIdx.size() - 1);
                else break;
            }
            hullIdx.add(idx);
        }
        if (hullIdx.size() > 1) hullIdx.remove(hullIdx.size() - 1);

        for (int idx : hullIdx) vertices.add(pts.get(idx));

        int m = vertices.size();
        if (m < 3) {
            buildFallbackBox(origin, 1.0f);
            return;
        }

        int[] front = new int[m];
        int[] back  = new int[m];
        for (int i = 0; i < m; i++) {
            front[i] = i;
            back[i]  = m - 1 - i;
        }
        Point3D p0 = vertices.get(0);
        float dFront = n.getX() * p0.getX() + n.getY() * p0.getY() + n.getZ() * p0.getZ();
        faces.add(new HullFace(front, n, dFront));
        faces.add(new HullFace(back, n.negate(), -dFront));

        buildEdgesAxesAndBounds();
    }

    private void buildFallbackBox(Point3D c, float half) {
        vertices.clear();
        faces.clear();
        for (int i = 0; i < 8; i++) {
            vertices.add(new Point3D(
                c.getX() + (((i & 1) == 0) ? -half : half),
                c.getY() + (((i & 2) == 0) ? -half : half),
                c.getZ() + (((i & 4) == 0) ? -half : half)));
        }
        int[][] quads = {
            {0, 2, 3, 1}, {4, 5, 7, 6},
            {0, 4, 6, 2}, {1, 3, 7, 5},
            {0, 1, 5, 4}, {2, 6, 7, 3}
        };
        Vector3D[] normals = {
            new Vector3D(0, 0, -1), new Vector3D(0, 0, 1),
            new Vector3D(-1, 0, 0), new Vector3D(1, 0, 0),
            new Vector3D(0, -1, 0), new Vector3D(0, 1, 0)
        };
        for (int i = 0; i < 6; i++) {
            Point3D p = vertices.get(quads[i][0]);
            float d = normals[i].dot(new Vector3D(p.getX(), p.getY(), p.getZ()));
            faces.add(new HullFace(quads[i], normals[i], d));
        }
        buildEdgesAxesAndBounds();
    }

    private void buildEdgesAxesAndBounds() {
        edges.clear();
        uniqueFaceNormals.clear();
        uniqueEdgeDirs.clear();

        // Build unique undirected edges
        java.util.HashSet<Long> edgeKeys = new java.util.HashSet<Long>();
        for (int fIdx = 0; fIdx < faces.size(); fIdx++) {
            HullFace f = faces.get(fIdx);
            int m = f.vertexIndices.length;
            for (int k = 0; k < m; k++) {
                int a = f.vertexIndices[k];
                int b = f.vertexIndices[(k + 1) % m];
                int lo = Math.min(a, b), hi = Math.max(a, b);
                long key = (((long) lo) << 32) | (hi & 0xffffffffL);
                if (edgeKeys.add(key)) {
                    Vector3D dir = vertices.get(hi).sub(vertices.get(lo)).normalized();
                    edges.add(new HullEdge(lo, hi, dir));
                }
            }
        }

        // Deduplicate face normals and edge directions up to sign (|u·v| ≈ 1)
        for (HullFace f : faces) addUniqueAxis(uniqueFaceNormals, f.normal);
        for (HullEdge e : edges) addUniqueAxis(uniqueEdgeDirs, e.dir);

        // Local bounding sphere (mean center + max vertex radius)
        if (vertices.isEmpty()) {
            localBoundingCenter = new Point3D();
            boundingRadius = 0.0f;
            return;
        }
        float cx = 0, cy = 0, cz = 0;
        for (Point3D v : vertices) {
            cx += v.getX(); cy += v.getY(); cz += v.getZ();
        }
        float invN = 1.0f / vertices.size();
        localBoundingCenter = new Point3D(cx * invN, cy * invN, cz * invN);
        float maxDistSq = 0.0f;
        for (Point3D v : vertices) {
            maxDistSq = Math.max(maxDistSq, v.distanceSquaredTo(localBoundingCenter));
        }
        boundingRadius = (float) Math.sqrt(maxDistSq);
    }

    private void addUniqueAxis(ArrayList<Vector3D> list, Vector3D dir) {
        if (dir.lengthSquared() < 1e-8f) return;
        for (Vector3D u : list) {
            if (Math.abs(u.dot(dir)) > 1.0f - 1e-4f) return;
        }
        list.add(dir);
    }
}

// ==========================================
// Factory: build ConvexHull for any RigidBody subclass
// ==========================================
ConvexHull buildConvexHullForBody(RigidBody body) {
    ArrayList<Point3D> pts = new ArrayList<Point3D>();

    if (body instanceof SquareBody) {
        SquareBody box = (SquareBody) body;
        float hx = box.width * 0.5f, hy = box.height * 0.5f, hz = box.depth * 0.5f;
        for (int i = 0; i < 8; i++) {
            pts.add(new Point3D(
                box.geometricCenter.getX() + (((i & 1) == 0) ? -hx : hx),
                box.geometricCenter.getY() + (((i & 2) == 0) ? -hy : hy),
                box.geometricCenter.getZ() + (((i & 4) == 0) ? -hz : hz)));
        }
    } else if (body instanceof TriangleBody) {
        TriangleBody tri = (TriangleBody) body;
        pts.add(new Point3D(tri.x1, tri.y1, tri.z1));
        pts.add(new Point3D(tri.x2, tri.y2, tri.z2));
        pts.add(new Point3D(tri.x3, tri.y3, tri.z3));
    } else if (body instanceof cylenderBody) {
        cylenderBody cyl = (cylenderBody) body;
        int detail = 16;
        float halfH = cyl.height * 0.5f;
        float cy = cyl.geometricCenter.getY();
        for (int i = 0; i < detail; i++) {
            float angle = TWO_PI * i / detail;
            float x = cos(angle) * cyl.radius;
            float z = sin(angle) * cyl.radius;
            pts.add(new Point3D(x, cy - halfH, z));
            pts.add(new Point3D(x, cy + halfH, z));
        }
    } else if (body instanceof GraphBody) {
        GraphBody gb = (GraphBody) body;
        for (GraphNode node : gb.nodes) {
            pts.add(new Point3D(node.localPos.getX(), node.localPos.getY(), node.localPos.getZ()));
        }
    }

    return new ConvexHull(body, pts);
}
