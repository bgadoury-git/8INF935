// ==========================================
// NarrowPhaseTests: ConvexHull, Asymmetric SAT & ContactResolver tests
// ==========================================

class NarrowPhaseTests {
    int m_failures = 0;

    void run() {
        m_failures = 0;
        testBoxHullAxisDeduplication();
        testPlanarTriangleHull();
        testGraphBodyHullsAllPatterns();
        testCylinderHullAndBounds();
        testHullPlaneContacts();
        testHullHullSATAndContacts();
        testLinearProgrammingHullCollisions();
        testContactResolutionBounceAndSpin();
        testBenchmarkWorldParity();
        testArenaSimulationStep();
        if (m_failures == 0) println("NarrowPhaseTests: All tests passed!");
        else println("NarrowPhaseTests: " + m_failures + " test(s) FAILED");
    }

    // A box hull must merge coplanar triangles into 6 faces, 12 edges, 3 unique normals, 3 unique edge dirs
    void testBoxHullAxisDeduplication() {
        boolean passed = true;
        SquareBody box = new SquareBody(new Point3D(0, 0, 0), new Quaternion(), 10.0f,
                                        40, 20, 30, new Vector3D(0.5f, -0.3f, 0.2f));
        ConvexHull hull = box.getCollisionHull();
        passed &= expect(hull.vertices.size() == 8, "Box hull: 8 vertices (got " + hull.vertices.size() + ")");
        passed &= expect(hull.faces.size() == 6, "Box hull: 6 merged faces (got " + hull.faces.size() + ")");
        passed &= expect(hull.edges.size() == 12, "Box hull: 12 unique edges (got " + hull.edges.size() + ")");
        passed &= expect(hull.uniqueFaceNormals.size() == 3, "Box hull: 3 unique face normals (got " + hull.uniqueFaceNormals.size() + ")");
        passed &= expect(hull.uniqueEdgeDirs.size() == 3, "Box hull: 3 unique edge dirs (got " + hull.uniqueEdgeDirs.size() + ")");
        report(passed, "NarrowPhase (Box ConvexHull deduplication)");
    }

    void testPlanarTriangleHull() {
        boolean passed = true;
        TriangleBody tri = new TriangleBody(new Point3D(0, 0, 0), new Quaternion(), 5.0f,
            0, -20, 0, -20, 15, 0, 20, 15, 0);
        ConvexHull hull = tri.getCollisionHull();
        passed &= expect(hull.isPlanar, "Triangle hull: marked planar");
        passed &= expect(hull.vertices.size() == 3, "Triangle hull: 3 vertices (got " + hull.vertices.size() + ")");
        passed &= expect(hull.faces.size() == 2, "Triangle hull: 2 opposing faces (got " + hull.faces.size() + ")");
        passed &= expect(hull.edges.size() == 3, "Triangle hull: 3 edges (got " + hull.edges.size() + ")");
        report(passed, "NarrowPhase (TriangleBody planar hull)");
    }

    // Every GraphNode of every GraphShapePattern must lie inside or on the ConvexHull
    void testGraphBodyHullsAllPatterns() {
        boolean passed = true;
        for (GraphShapePattern pat : GraphShapePattern.values()) {
            GraphBody gb = new GraphBody(new Point3D(0, 0, 0), new Quaternion(), 15.0f,
                18, pat, 30.0f, 0.15f, new Vector3D(0.4f, -0.2f, 0.1f));
            ConvexHull hull = gb.getCollisionHull();
            passed &= expect(hull.faces.size() >= 4, "GraphBody " + pat + ": valid closed hull (faces=" + hull.faces.size() + ")");

            for (GraphNode node : gb.nodes) {
                for (HullFace f : hull.faces) {
                    float signed = f.normal.getX() * node.localPos.getX()
                                 + f.normal.getY() * node.localPos.getY()
                                 + f.normal.getZ() * node.localPos.getZ()
                                 - f.planeOffset;
                    passed &= expect(signed <= 1e-2f, "GraphBody " + pat + ": node inside hull (signed=" + signed + ")");
                }
                float d = node.localPos.distanceTo(hull.localBoundingCenter);
                passed &= expect(d <= hull.boundingRadius + 1e-3f, "GraphBody " + pat + ": node inside bounding sphere");
            }
        }
        report(passed, "NarrowPhase (GraphBody hulls all patterns)");
    }

    void testCylinderHullAndBounds() {
        boolean passed = true;
        cylenderBody cyl = new cylenderBody(new Point3D(10, 20, 30), new Quaternion(), 12.0f, 20.0f, 50.0f, 1.0f, 4.0f, 1.0f);
        ConvexHull hull = cyl.getCollisionHull();
        passed &= expect(hull.vertices.size() == 32, "Cylinder hull: 32 vertices (got " + hull.vertices.size() + ")");
        passed &= expect(hull.faces.size() >= 18, "Cylinder hull: 2 caps + 16 sides (got " + hull.faces.size() + ")");

        BroadPhase bp = new BroadPhase();
        bp.addBody(cyl);
        bp.update();
        BoundingSphere s = bp.getSphere(cyl);
        passed &= expect(s != null && s.radius > 30.0f && s.radius < 40.0f, "Cylinder broad-phase sphere tight (r=" + (s != null ? s.radius : -1) + ")");
        report(passed, "NarrowPhase (Cylinder hull & bounds)");
    }

    void testHullPlaneContacts() {
        boolean passed = true;
        CollisionDetector det = new CollisionDetector();
        BroadPhasePlane floor = new BroadPhasePlane(new Vector3D(0, -1, 0), new Point3D(0, 100, 0), "floor");

        // Flat box resting slightly below floor: 4 bottom corners penetrate by 5
        SquareBody flatBox = new SquareBody(new Point3D(0, 95, 0), new Quaternion(), 10.0f, 20, 20, 20);
        CollisionData data = new CollisionData();
        det.hullAndPlane(flatBox, flatBox.getCollisionHull(), floor, data);
        passed &= expect(data.contacts.size() == 4, "Box-Plane flat: 4 corner contacts (got " + data.contacts.size() + ")");
        for (Contact c : data.contacts) {
            passed &= expect(near(c.penetration, 5.0f), "Box-Plane flat: penetration == 5 (got " + c.penetration + ")");
            passed &= expect(near(c.point.getY(), 100.0f), "Box-Plane flat: contact projected onto plane y=100");
        }

        // GraphBody overlapping the floor
        GraphBody gb = new GraphBody(new Point3D(0, 95, 0), new Quaternion(), 10.0f, 16, GraphShapePattern.CLUSTER, 25.0f, 0.1f, new Vector3D());
        CollisionData gbData = new CollisionData();
        det.hullAndPlane(gb, gb.getCollisionHull(), floor, gbData);
        passed &= expect(!gbData.contacts.isEmpty(), "GraphBody-Plane: detects penetrating hull vertices");
        report(passed, "NarrowPhase (Hull vs. Plane)");
    }

    void testHullHullSATAndContacts() {
        boolean passed = true;
        CollisionDetector det = new CollisionDetector();

        // 1. Separated boxes
        SquareBody a = new SquareBody(new Point3D(0, 0, 0), new Quaternion(), 10.0f, 20);
        SquareBody b = new SquareBody(new Point3D(25, 0, 0), new Quaternion(), 10.0f, 20);
        CollisionData sep = new CollisionData();
        det.hullAndHull(a, a.getCollisionHull(), b, b.getCollisionHull(), sep);
        passed &= expect(sep.contacts.isEmpty(), "Hull-Hull: separated boxes have 0 contacts");

        // 2. Overlapping boxes along X (overlap = 4)
        SquareBody c = new SquareBody(new Point3D(16, 0, 0), new Quaternion(), 10.0f, 20);
        CollisionData hit = new CollisionData();
        det.hullAndHull(a, a.getCollisionHull(), c, c.getCollisionHull(), hit);
        passed &= expect(!hit.contacts.isEmpty(), "Hull-Hull: overlapping boxes generate contacts");
        if (!hit.contacts.isEmpty()) {
            Contact ct = hit.contacts.get(0);
            passed &= expect(near(ct.normal.getX(), -1.0f), "Hull-Hull: normal points B -> A (-X, got " + ct.normal + ")");
            passed &= expect(near(ct.penetration, 4.0f), "Hull-Hull: penetration == 4 (got " + ct.penetration + ")");
        }

        // 3. Edge-edge contact: rotated 45° around Z and tilted around X
        Quaternion q45 = new Quaternion(new Vector3D(0, 0, 1), PI * 0.25f);
        Quaternion qEdge = new Quaternion(new Vector3D(1, 0, 0), PI * 0.25f);
        SquareBody rotA = new SquareBody(new Point3D(0, 0, 0), q45, 10.0f, 20);
        SquareBody rotB = new SquareBody(new Point3D(0, 26, 0), qEdge, 10.0f, 20);
        CollisionData edgeHit = new CollisionData();
        det.hullAndHull(rotA, rotA.getCollisionHull(), rotB, rotB.getCollisionHull(), edgeHit);
        passed &= expect(!edgeHit.contacts.isEmpty(), "Hull-Hull: rotated edge-edge overlap detected");

        // 4. GraphBody vs. SquareBody
        GraphBody gb = new GraphBody(new Point3D(5, 0, 0), new Quaternion(), 10.0f, 14, GraphShapePattern.TREFOIL_KNOT, 20.0f, 0.1f, new Vector3D());
        CollisionData gbHit = new CollisionData();
        det.hullAndHull(a, a.getCollisionHull(), gb, gb.getCollisionHull(), gbHit);
        passed &= expect(!gbHit.contacts.isEmpty(), "Hull-Hull: SquareBody vs GraphBody overlap detected");

        // 5. TriangleBody vs. SquareBody
        TriangleBody tri = new TriangleBody(new Point3D(8, 0, 0), new Quaternion(), 5.0f,
            0, -15, 0, -15, 15, 0, 15, 15, 0);
        CollisionData triHit = new CollisionData();
        det.hullAndHull(a, a.getCollisionHull(), tri, tri.getCollisionHull(), triHit);
        passed &= expect(!triHit.contacts.isEmpty(), "Hull-Hull: SquareBody vs TriangleBody overlap detected");

        report(passed, "NarrowPhase (Hull vs. Hull SAT)");
    }

    void testContactResolutionBounceAndSpin() {
        boolean passed = true;
        BroadPhase bp = new BroadPhase();
        bp.addPlane(new Vector3D(0, -1, 0), new Point3D(0, 100, 0), "floor");

        // Rotated box hitting the floor off-center must bounce upward and acquire angular velocity
        Quaternion qTilt = new Quaternion(new Vector3D(0, 0, 1), 0.35f);
        SquareBody box = new SquareBody(new Point3D(0, 90, 0), qTilt, 10.0f, 20);
        box.setVelocity(new Vector3D(0, 80, 0)); // moving downward (+Y)
        bp.addBody(box);
        bp.update();

        CollisionDetector det = new CollisionDetector();
        ContactResolver res = new ContactResolver();
        CollisionData data = det.narrowPhase(bp);
        passed &= expect(!data.contacts.isEmpty(), "Resolver: contact generated before resolution");
        res.resolveContacts(data);

        passed &= expect(box.getVelocity().getY() < 0.0f, "Resolver: downward box bounces upward (vy=" + box.getVelocity().getY() + ")");
        passed &= expect(box.getAngularVelocity().length() > 0.1f, "Resolver: off-center hit induces spin (omega=" + box.getAngularVelocity().length() + ")");

        // Check no corner remains deeply penetrating after position resolution
        CollisionData after = det.narrowPhase(bp);
        float maxPen = 0.0f;
        for (Contact c : after.contacts) maxPen = Math.max(maxPen, c.penetration);
        passed &= expect(maxPen < 3.0f, "Resolver: penetration reduced after position correction (maxPen=" + maxPen + ")");

        report(passed, "NarrowPhase (ContactResolver bounce & spin)");
    }

    void testLinearProgrammingHullCollisions() {
        boolean passed = true;
        CollisionDetector lp = new CollisionDetector(CollisionMethod.LINEAR_PROGRAMMING);

        SquareBody a = new SquareBody(new Point3D(0, 0, 0), new Quaternion(), 10.0f, 20);
        SquareBody separated = new SquareBody(new Point3D(25, 0, 0), new Quaternion(), 10.0f, 20);
        CollisionData noHit = new CollisionData();
        lp.hullAndHullLinearProgram(a, a.getCollisionHull(),
                                    separated, separated.getCollisionHull(), noHit);
        passed &= expect(noHit.contacts.isEmpty(), "LP hull-hull: separated boxes have 0 contacts");

        SquareBody overlapping = new SquareBody(new Point3D(16, 0, 0), new Quaternion(), 10.0f, 20);
        CollisionData hit = new CollisionData();
        lp.hullAndHullLinearProgram(a, a.getCollisionHull(),
                                    overlapping, overlapping.getCollisionHull(), hit);
        passed &= expect(hit.contacts.size() == 1, "LP hull-hull: overlap produces one LP witness");
        if (!hit.contacts.isEmpty()) {
            Contact contact = hit.contacts.get(0);
            passed &= expect(near(contact.penetration, 4.0f), "LP hull-hull: box penetration == 4");
            passed &= expect(near(contact.normal.getX(), -1.0f), "LP hull-hull: normal points B -> A (-X)");
        }

        Quaternion q = new Quaternion(new Vector3D(1, 2, 1).normalized(), 0.55f);
        SquareBody rotated = new SquareBody(new Point3D(7, 4, 0), q, 10.0f, 20);
        CollisionData rotatedHit = new CollisionData();
        lp.hullAndHullLinearProgram(a, a.getCollisionHull(),
                                    rotated, rotated.getCollisionHull(), rotatedHit);
        passed &= expect(!rotatedHit.contacts.isEmpty(), "LP hull-hull: rotated boxes overlap");

        GraphBody graph = new GraphBody(new Point3D(6, 1, 0), new Quaternion(), 10.0f,
            14, GraphShapePattern.TREFOIL_KNOT, 20.0f, 0.1f, new Vector3D());
        CollisionData graphHit = new CollisionData();
        lp.hullAndHullLinearProgram(a, a.getCollisionHull(),
                                    graph, graph.getCollisionHull(), graphHit);
        passed &= expect(!graphHit.contacts.isEmpty(), "LP hull-hull: SquareBody vs GraphBody overlap");
        report(passed, "NarrowPhase (Linear programming hull collisions)");
    }

    void testBenchmarkWorldParity() {
        boolean passed = true;
        CollisionBenchmarkWorld sat = new CollisionBenchmarkWorld(CollisionMethod.SAT);
        CollisionBenchmarkWorld lp = new CollisionBenchmarkWorld(CollisionMethod.LINEAR_PROGRAMMING);
        sat.reset(width * 0.25f);
        lp.reset(width * 0.75f);

        for (int step = 0; step < 120; step++) {
            sat.step(PhysicsConstants.FIXED_TIMESTEP);
            lp.step(PhysicsConstants.FIXED_TIMESTEP);
        }

        passed &= expect(sat.resolvedContacts > 0, "Benchmark SAT world resolves benchmark contacts");
        passed &= expect(lp.resolvedContacts > 0, "Benchmark LP world resolves benchmark contacts");
        for (RigidBody body : sat.bodies) {
            passed &= expect(finiteBodyState(body), "Benchmark SAT world keeps finite body state");
        }
        for (RigidBody body : lp.bodies) {
            passed &= expect(finiteBodyState(body), "Benchmark LP world keeps finite body state");
        }
        println("  SAT benchmark: " + nf(sat.averageMicroseconds(), 1, 2) + " us/step"
              + " | LP benchmark: " + nf(lp.averageMicroseconds(), 1, 2) + " us/step"
              + " | LP/SAT: " + nf(lp.averageMicroseconds() / max(1e-6f, sat.averageMicroseconds()), 1, 2) + "x");
        report(passed, "NarrowPhase (SAT/LP benchmark worlds)");
    }

    // End-to-end arena simulation with mixed shapes (SquareBody, TriangleBody, cylenderBody, GraphBody)
    void testArenaSimulationStep() {
        boolean passed = true;
        initArena();
        arenaGravity.enabled = true;
        for (int step = 0; step < 180; step++) {
            arenaPhysicsStep(PhysicsConstants.FIXED_TIMESTEP);
        }
        passed &= expect(arenaBodies.size() == ARENA_START_CUBES, "Arena sim: all " + ARENA_START_CUBES + " mixed bodies stayed inside arena (got " + arenaBodies.size() + ")");
        for (RigidBody b : arenaBodies) {
            Point3D p = b.getPosition();
            boolean finite = Float.isFinite(p.getX()) && Float.isFinite(p.getY()) && Float.isFinite(p.getZ())
                          && Float.isFinite(b.getVelocity().length()) && Float.isFinite(b.getAngularVelocity().length());
            passed &= expect(finite, "Arena sim: finite state for " + b.getClass().getSimpleName());
        }
        report(passed, "NarrowPhase (Arena mixed-shape simulation)");
    }

    boolean finiteBodyState(RigidBody body) {
        Point3D p = body.getPosition();
        return Float.isFinite(p.getX()) && Float.isFinite(p.getY()) && Float.isFinite(p.getZ())
            && Float.isFinite(body.getVelocity().length())
            && Float.isFinite(body.getAngularVelocity().length());
    }

    boolean near(float a, float b) { return Math.abs(a - b) < 1e-3f; }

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
