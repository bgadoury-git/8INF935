class BroadPhaseTests {
    int m_failures = 0;

    void run() {
        m_failures = 0;
        testSphereBasics();
        testBoxSphere();
        testStraddlingPair();
        testMatchesBruteForce();
        testPlanes();
        if (m_failures == 0) println("BroadPhaseTests: All tests passed!");
        else println("BroadPhaseTests: " + m_failures + " test(s) FAILED");
    }

    void testSphereBasics() {
        boolean passed = true;
        BoundingSphere a = new BoundingSphere(new Point3D(0, 0, 0), 1);
        BoundingSphere b = new BoundingSphere(new Point3D(1.5f, 0, 0), 1);
        BoundingSphere c = new BoundingSphere(new Point3D(3, 0, 0), 0.5f);
        passed &= expect(a.overlaps(b), "Sphere: overlapping spheres detected");
        passed &= expect(!a.overlaps(c), "Sphere: separated spheres rejected");
        passed &= expect(b.overlaps(c), "Sphere: touching spheres count as overlap");

        BroadPhasePlane floor = new BroadPhasePlane(new Vector3D(0, -1, 0), new Point3D(0, 10, 0), null);
        BoundingSphere high = new BoundingSphere(new Point3D(0, 5, 0), 2);
        BoundingSphere low  = new BoundingSphere(new Point3D(0, 9, 0), 2);
        passed &= expect(near(high.signedDistanceToPlane(floor), 5), "Plane: signed distance t = n·(C − P)");
        passed &= expect(!high.touchesPlane(floor), "Plane: sphere above the floor rejected");
        passed &= expect(low.touchesPlane(floor), "Plane: sphere touching the floor detected");
        report(passed, "BroadPhase (sphere basics)");
    }

    // Rotated box: all 8 corners must lie inside the bounding sphere
    void testBoxSphere() {
        boolean passed = true;
        Quaternion q = new Quaternion(new Vector3D(1, 2, 3).normalized(), 0.8f);
        SquareBody box = new SquareBody(new Point3D(100, 50, -20), q, 10.0f, 40, 20, 30, new Vector3D(0.6f, 0, 0));
        BroadPhaseEntry e = new BroadPhaseEntry(box, null, 0);
        Matrix4 m = box.getRotationMatrix();
        for (int i = 0; i < 8; i++) {
            Point3D local = new Point3D(
                box.geometricCenter.getX() + (((i & 1) == 0) ? -20 : 20),
                box.geometricCenter.getY() + (((i & 2) == 0) ? -10 : 10),
                box.geometricCenter.getZ() + (((i & 4) == 0) ? -15 : 15));
            float d = m.transform(local).distanceTo(e.sphere.center);
            passed &= expect(d <= e.sphere.radius + 1e-3f, "Box sphere: corner " + i + " inside (d=" + d + ")");
        }
        report(passed, "BroadPhase (box bounding sphere)");
    }

    // Two objects that both cross a split plane: still found, and reported only once
    void testStraddlingPair() {
        boolean passed = true;
        BroadPhase bp = new BroadPhase();
        bp.setWorldBounds(new Point3D(-100, -100, -100), new Point3D(100, 100, 100));
        bp.tree.useMedianSplit = false;
        bp.tree.maxItemsPerLeaf = 1;
        RigidBody a = boxAt(-2, 0, 0, 10);
        RigidBody b = boxAt( 2, 0, 0, 10);
        RigidBody far1 = boxAt(-80, -80, -80, 10);
        RigidBody far2 = boxAt( 80,  80,  80, 10);
        bp.addBody(a, null);  bp.addBody(b, null);
        bp.addBody(far1, null);  bp.addBody(far2, null);
        bp.update();
        passed &= expect(bp.getPotentialContacts().size() == 1, "Straddling: exactly one pair (got " + bp.getPotentialContacts().size() + ")");
        report(passed, "BroadPhase (straddling objects)");
    }

    // Random scenes: k-d tree results must equal brute force exactly, for both split modes
    void testMatchesBruteForce() {
        boolean passed = true;
        randomSeed(935);
        for (int scene = 0; scene < 20; scene++) {
            BroadPhase bp = new BroadPhase();
            bp.setWorldBounds(new Point3D(0, 0, -300), new Point3D(600, 600, 300));
            ArrayList<RigidBody> list = new ArrayList<RigidBody>();
            int n = 10 + scene * 4;
            for (int i = 0; i < n; i++) {
                RigidBody body = boxAt(random(0, 600), random(0, 600), random(-300, 300), random(10, 60));
                list.add(body);
                bp.addBody(body, null);
            }
            for (int mode = 0; mode < 2; mode++) {
                bp.tree.useMedianSplit = (mode == 0);
                bp.update();

                java.util.HashSet<String> fromTree = new java.util.HashSet<String>();
                for (PotentialContact c : bp.getPotentialContacts()) fromTree.add(key(list, c.bodyA, c.bodyB));

                java.util.HashSet<String> brute = new java.util.HashSet<String>();
                for (int i = 0; i < n; i++)
                    for (int j = i + 1; j < n; j++)
                        if (bp.getSphere(list.get(i)).overlaps(bp.getSphere(list.get(j))))
                            brute.add(key(list, list.get(i), list.get(j)));

                String tag = "[scene " + scene + ", " + (mode == 0 ? "median" : "midpoint") + "]";
                passed &= expect(fromTree.equals(brute), "Brute force: same pairs " + tag + " tree=" + fromTree.size() + " brute=" + brute.size());
                passed &= expect(fromTree.size() == bp.getPotentialContacts().size(), "Brute force: no duplicate pairs " + tag);
                passed &= expect(bp.tree.sphereTests <= bp.naivePairCount(), "Brute force: never more tests than naive " + tag);
            }
        }
        report(passed, "BroadPhase (k-d tree == brute force)");
    }

    // Six-wall arena: only boxes near a wall are reported
    void testPlanes() {
        boolean passed = true;
        BroadPhase bp = new BroadPhase();
        String floorTag = "floor";
        bp.addPlane(new Vector3D(0, -1, 0), new Point3D(0, 500, 0), floorTag);   // 地面 / floor
        bp.addPlane(new Vector3D(0,  1, 0), new Point3D(0,   0, 0), "ceiling");  // 天花板 / ceiling
        RigidBody nearFloor = boxAt(100, 490, 0, 20);
        RigidBody middle    = boxAt(100, 250, 0, 20);
        bp.addBody(nearFloor, "boxA");
        bp.addBody(middle, "boxB");
        bp.update();
        ArrayList<PotentialPlaneContact> pc = bp.getPlaneContacts();
        passed &= expect(pc.size() == 1, "Planes: one plane contact (got " + pc.size() + ")");
        if (pc.size() == 1) {
            passed &= expect(pc.get(0).body == nearFloor, "Planes: the body near the floor");
            passed &= expect(pc.get(0).plane.tag == floorTag, "Planes: tag passed through");
            passed &= expect("boxA".equals(pc.get(0).primitive), "Planes: primitive passed through");
        }
        report(passed, "BroadPhase (planes)");
    }

    // ---------- helpers ----------

    // Randomly oriented cube of side size centered at (x, y, z)
    RigidBody boxAt(float x, float y, float z, float size) {
        Quaternion q = new Quaternion(new Vector3D(random(-1, 1), random(-1, 1), random(-1, 1)).normalized(), random(TWO_PI));
        return new SquareBody(new Point3D(x, y, z), q, 1.0f, size);
    }

    String key(ArrayList<RigidBody> list, RigidBody a, RigidBody b) {
        int i = list.indexOf(a), j = list.indexOf(b);
        return Math.min(i, j) + "-" + Math.max(i, j);
    }

    boolean near(float a, float b) { return Math.abs(a - b) < 1e-4f; }

    boolean expect(boolean condition, String name) {
        if (!condition) {
            println("  [FAILED] " + name);
            m_failures++;
        }
        return condition;
    }

    void report(boolean passed, String suite) {
        if (passed) println(suite + ": All tests passed!");
    }
}
