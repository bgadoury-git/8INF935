// ==========================================
// Broad phase entry point
// ------------------------------------------
// Every physics step:
//   1. refresh every bounding sphere
//   2. rebuild the kd-tree
//   3. sphere–sphere tests inside each leaf -> potentialContacts
//   4. sphere–plane test of every sphere against every plane -> planeContacts
// The narrow phase only reads getPotentialContacts() and getPlaneContacts().
// ==========================================

// ==========================================
// One body registered in the broad phase
// ==========================================
class BroadPhaseEntry {
    int            id;               // index for this step (used for dedupe)
    RigidBody      body;
    Object         primitive;        // Box/Primitive, passed through as is
    float          fallbackRadius;   // radius used for non-box bodies
    BoundingSphere sphere;

    BroadPhaseEntry(RigidBody body, Object primitive, float fallbackRadius) {
        this.body           = body;
        this.primitive      = primitive;
        this.fallbackRadius = fallbackRadius;
        refresh();
    }

    // Recompute the bounding sphere from the body's current state
    void refresh() {
        if (primitive instanceof ConvexHull) {
            sphere = ((ConvexHull) primitive).getWorldBoundingSphere();
        } else if (body instanceof SquareBody) {
            SquareBody box = (SquareBody) body;
            Point3D c = box.getRotationMatrix().transform(box.geometricCenter);
            float r = 0.5f * (float) Math.sqrt(box.width * box.width + box.height * box.height + box.depth * box.depth);
            sphere = new BoundingSphere(c, r);
        } else {
            sphere = new BoundingSphere(body.getPosition(), fallbackRadius);
        }
    }
}

// ==========================================
// BroadPhase system
// ==========================================
class BroadPhase {
    ArrayList<BroadPhaseEntry> entries = new ArrayList<BroadPhaseEntry>();
    ArrayList<BroadPhasePlane> planes  = new ArrayList<BroadPhasePlane>();
    KdTree tree = new KdTree();

    // broad-phase outputs (overwritten by each update())
    ArrayList<PotentialContact>      potentialContacts = new ArrayList<PotentialContact>();
    ArrayList<PotentialPlaneContact> planeContacts     = new ArrayList<PotentialPlaneContact>();

    // World bounds (usually the arena box), only used for the root region and drawing
    float[] worldMin = new float[3];
    float[] worldMax = new float[3];
    boolean hasWorldBounds = false;

    int lastPlaneTests = 0;

    // ---------- registration ----------

    void setWorldBounds(Point3D mn, Point3D mx) {
        worldMin[0] = mn.getX();  worldMin[1] = mn.getY();  worldMin[2] = mn.getZ();
        worldMax[0] = mx.getX();  worldMax[1] = mx.getY();  worldMax[2] = mx.getZ();
        hasWorldBounds = true;
    }

    // Register a body; auto-attaches its ConvexHull primitive
    void addBody(RigidBody body) {
        addBody(body, body.getCollisionHull(), 50.0f);
    }

    // Register a body; primitive is the ConvexHull (pass null if none)
    void addBody(RigidBody body, Object primitive) {
        addBody(body, primitive, 50.0f);
    }

    void addBody(RigidBody body, Object primitive, float fallbackRadius) {
        entries.add(new BroadPhaseEntry(body, primitive, fallbackRadius));
    }

    void removeBody(RigidBody body) {
        for (int i = entries.size() - 1; i >= 0; i--) {
            if (entries.get(i).body == body) entries.remove(i);
        }
    }

    void clearBodies() {
        entries.clear();
        potentialContacts.clear();
        planeContacts.clear();
        tree.root = null;
    }

    // Register a plane: normal points into the arena; tag is the Plane object
    BroadPhasePlane addPlane(Vector3D normal, Point3D pointOnPlane, Object tag) {
        BroadPhasePlane p = new BroadPhasePlane(normal, pointOnPlane, tag);
        planes.add(p);
        return p;
    }

    void clearPlanes() {
        planes.clear();
    }

    // ---------- every physics step ----------

    void update() {
        // 1. Refresh the bounding spheres and number them for this step
        for (int i = 0; i < entries.size(); i++) {
            BroadPhaseEntry e = entries.get(i);
            e.id = i;
            e.refresh();
        }

        // 2. Root region = world bounds all spheres (bodies that left the arena are still covered)
        float[] mn = new float[3];
        float[] mx = new float[3];
        computeRootBounds(mn, mx);

        // 3. Rebuild the k-d tree, then collect potential pairs inside the leaves
        tree.build(entries, mn, mx);
        potentialContacts.clear();
        tree.collectPairs(potentialContacts);

        // 4. Sphere–plane: planes are infinite, they stay out of the tree and are tested directly
        planeContacts.clear();
        lastPlaneTests = 0;
        for (BroadPhaseEntry e : entries) {
            for (BroadPhasePlane p : planes) {
                lastPlaneTests++;
                if (e.sphere.touchesPlane(p)) {
                    planeContacts.add(new PotentialPlaneContact(e.body, e.primitive, p));
                }
            }
        }
    }

    void computeRootBounds(float[] mn, float[] mx) {
        boolean init = hasWorldBounds;
        if (hasWorldBounds) {
            for (int a = 0; a < 3; a++) { mn[a] = worldMin[a]; mx[a] = worldMax[a]; }
        }
        for (BroadPhaseEntry e : entries) {
            for (int a = 0; a < 3; a++) {
                if (!init) { mn[a] = e.sphere.getMin(a); mx[a] = e.sphere.getMax(a); }
                else {
                    mn[a] = Math.min(mn[a], e.sphere.getMin(a));
                    mx[a] = Math.max(mx[a], e.sphere.getMax(a));
                }
            }
            init = true;
        }
        if (!init) {
            // no bodies and no world bounds
            for (int a = 0; a < 3; a++) { mn[a] = 0; mx[a] = 0; }
        }
    }

    // ---------- outputs for the narrow phase ----------

    ArrayList<PotentialContact>      getPotentialContacts() { return potentialContacts; }
    ArrayList<PotentialPlaneContact> getPlaneContacts()     { return planeContacts; }

    BoundingSphere getSphere(RigidBody body) {
        for (BroadPhaseEntry e : entries) if (e.body == body) return e.sphere;
        return null;
    }

    // Number of tests brute force would need, n ( n − 1 ) / 2, to compare with the kd-tree
    int naivePairCount() {
        int n = entries.size();
        return n * (n - 1) / 2;
    }

    String getStatsString() {
        return "Broad phase (kd-tree, " + (tree.useMedianSplit ? "median" : "midpoint") + " split)"
             + " | bodies " + entries.size()
             + " | leaves " + tree.leafCount
             + " | depth " + tree.treeDepth
             + " | sphere tests " + tree.sphereTests + " / naive " + naivePairCount()
             + " | body pairs " + potentialContacts.size()
             + " | plane hits " + planeContacts.size();
    }

    // ---------- real time visualization ----------

    // Draw the kd-tree and the bounding spheres in the 3D scene (call after camera(), before the HUD)
    void drawDebug(boolean showTree, boolean showSpheres) {
        if (showTree) tree.draw();
        if (!showSpheres) return;

        // mark which bodies appear in the broad-phase results
        java.util.HashSet<RigidBody> inPair  = new java.util.HashSet<RigidBody>();
        java.util.HashSet<RigidBody> inPlane = new java.util.HashSet<RigidBody>();
        for (PotentialContact c : potentialContacts) { inPair.add(c.bodyA); inPair.add(c.bodyB); }
        for (PotentialPlaneContact c : planeContacts) inPlane.add(c.body);

        sphereDetail(10);
        noFill();
        strokeWeight(1.0f);
        for (BroadPhaseEntry e : entries) {
            // magenta = may hit another body; orange = may touch a plane; yellow-green = clear (red/green/blue are the split planes)
            if (inPair.contains(e.body))       stroke(255, 40, 200, 220);
            else if (inPlane.contains(e.body)) stroke(255, 170, 40, 200);
            else                               stroke(190, 255, 90, 120);
            pushMatrix();
            translate(e.sphere.center.getX(), e.sphere.center.getY(), e.sphere.center.getZ());
            sphere(e.sphere.radius);
            popMatrix();
        }

        // A magenta line between the two bodies of every potential pair
        stroke(255, 40, 200, 230);
        strokeWeight(2.5f);
        for (PotentialContact c : potentialContacts) {
            BoundingSphere a = getSphere(c.bodyA);
            BoundingSphere b = getSphere(c.bodyB);
            if (a == null || b == null) continue;
            line(a.center.getX(), a.center.getY(), a.center.getZ(),
                 b.center.getX(), b.center.getY(), b.center.getZ());
        }
    }
}
