// ==========================================
// ImpulseTests: checks the ImpulseResolver (Impulses.pde) on hand-made contacts
// ------------------------------------------
// The contacts are built by hand (no narrow phase) so each test checks
// only the impulse math. Penetration is 0: no position correction.
// Results are printed to the console at startup.
// ==========================================

class ImpulseTests {
    int m_failures = 0;

    void run() {
        m_failures = 0;
        testHeadOnElasticSwap();
        testRestitutionRatio();
        testWallBounce();
        testRestingBoxNoBounceNoSpin();
        testFrictionCone();
        testOffCenterHitSpinsWithoutCreatingEnergy();
        testSeparatingContactIgnored();
        if (m_failures == 0) println("ImpulseTests: All tests passed!");
        else println("ImpulseTests: " + m_failures + " test(s) FAILED");
    }

    // Equal masses, e = 1, head-on: velocities are exchanged, momentum is conserved
    void testHeadOnElasticSwap() {
        boolean passed = true;
        SquareBody a = box(-10, 0, 0);
        SquareBody b = box(10, 0, 0);
        a.setVelocity(new Vector3D(100, 0, 0));
        b.setVelocity(new Vector3D(0, 0, 0));
        float pBefore = a.getMass() * 100.0f;

        // n points from B toward A: -x
        CollisionData data = single(new Contact(a, b, new Point3D(0, 0, 0), new Vector3D(-1, 0, 0), 0.0f, 1.0f, 0.0f));
        new ImpulseResolver().resolveContacts(data);

        float pAfter = a.getMass() * a.getVelocity().getX() + b.getMass() * b.getVelocity().getX();
        passed &= expect(near(a.getVelocity().getX(), 0.0f, 0.01f), "Head-on e=1: A stops (vA=" + a.getVelocity().getX() + ")");
        passed &= expect(near(b.getVelocity().getX(), 100.0f, 0.01f), "Head-on e=1: B takes the speed (vB=" + b.getVelocity().getX() + ")");
        passed &= expect(near(pAfter, pBefore, 0.01f), "Head-on: momentum conserved (" + pBefore + " -> " + pAfter + ")");
        passed &= expect(a.getAngularVelocity().length() < 1e-4f, "Head-on through centers: no spin");
        report(passed, "Impulses (head-on elastic swap)");
    }

    // Separating speed after = e * approach speed
    void testRestitutionRatio() {
        boolean passed = true;
        SquareBody a = box(-10, 0, 0);
        SquareBody b = box(10, 0, 0);
        a.setVelocity(new Vector3D(60, 0, 0));
        b.setVelocity(new Vector3D(-40, 0, 0));   // approach speed = 100

        CollisionData data = single(new Contact(a, b, new Point3D(0, 0, 0), new Vector3D(-1, 0, 0), 0.0f, 0.5f, 0.0f));
        new ImpulseResolver().resolveContacts(data);

        float separating = b.getVelocity().getX() - a.getVelocity().getX();
        passed &= expect(near(separating, 50.0f, 0.01f), "e=0.5: separating speed 50 (got " + separating + ")");
        report(passed, "Impulses (restitution ratio)");
    }

    // Wall (bodyB = null, infinite mass): v.n flips sign, scaled by e
    void testWallBounce() {
        boolean passed = true;
        SquareBody a = box(0, 90, 0);
        a.setVelocity(new Vector3D(0, 100, 0));   // falling (+y is down)

        // Floor under the box, normal points up (-y) toward A
        CollisionData data = single(new Contact(a, null, new Point3D(0, 100, 0), new Vector3D(0, -1, 0), 0.0f, 0.8f, 0.0f));
        new ImpulseResolver().resolveContacts(data);

        passed &= expect(near(a.getVelocity().getY(), -80.0f, 0.01f), "Wall e=0.8: vy 100 -> -80 (got " + a.getVelocity().getY() + ")");
        report(passed, "Impulses (wall bounce)");
    }

    // A box landing slowly and flat touches with 4 corners: it must stop (no bounce)
    // and must NOT start spinning (the 4 corners share the impulse evenly)
    void testRestingBoxNoBounceNoSpin() {
        boolean passed = true;
        SquareBody a = box(0, 90, 0);   // size 20: bottom face at y = 100
        a.setVelocity(new Vector3D(0, 2.0f, 0));   // slow: below restingSpeedLimit

        CollisionData data = new CollisionData();
        for (int sx = -1; sx <= 1; sx += 2) {
            for (int sz = -1; sz <= 1; sz += 2) {
                data.contacts.add(new Contact(a, null, new Point3D(10 * sx, 100, 10 * sz), new Vector3D(0, -1, 0), 0.0f, 0.8f, 0.0f));
            }
        }
        ImpulseResolver res = new ImpulseResolver();
        res.resolveContacts(data);

        passed &= expect(Math.abs(a.getVelocity().getY()) < 0.05f, "Resting box: stops, no bounce (vy=" + a.getVelocity().getY() + ")");
        passed &= expect(a.getAngularVelocity().length() < 0.01f, "Resting box: no spin (omega=" + a.getAngularVelocity().length() + ")");
        passed &= expect(res.lastActiveContacts == 4, "Resting box: the 4 corners push (got " + res.lastActiveContacts + ")");
        report(passed, "Impulses (resting box, 4 contacts)");
    }

    // Friction slows sliding, and the friction impulse never exceeds mu * j_n
    void testFrictionCone() {
        boolean passed = true;
        float mu = 0.3f;
        SquareBody a = box(0, 90, 0);
        a.setVelocity(new Vector3D(200, 50, 0));   // sliding fast along x, falling along y

        Contact c = new Contact(a, null, new Point3D(0, 100, 0), new Vector3D(0, -1, 0), 0.0f, 0.0f, mu);
        ImpulseResolver res = new ImpulseResolver();
        res.resolveContacts(single(c));

        float jn = res.lastNormalImpulse[0];
        float lostTangentSpeed = 200.0f - a.getVelocity().getX();
        float tangentImpulse = a.getMass() * lostTangentSpeed;
        // Contact under the center: x friction also creates spin, so compare the linear part only
        passed &= expect(lostTangentSpeed > 0.0f, "Friction: sliding speed reduced (vx=" + a.getVelocity().getX() + ")");
        passed &= expect(tangentImpulse <= mu * jn * 1.001f, "Friction: |Jt| <= mu jn (" + tangentImpulse + " <= " + (mu * jn) + ")");
        report(passed, "Impulses (Coulomb friction cone)");
    }

    // Hit on a corner: the box starts spinning, and e = 1 must not create kinetic energy
    void testOffCenterHitSpinsWithoutCreatingEnergy() {
        boolean passed = true;
        SquareBody a = box(0, 90, 0);
        a.setVelocity(new Vector3D(0, 100, 0));
        float before = kineticEnergy(a);

        CollisionData data = single(new Contact(a, null, new Point3D(10, 100, 10), new Vector3D(0, -1, 0), 0.0f, 1.0f, 0.0f));
        new ImpulseResolver().resolveContacts(data);

        float after = kineticEnergy(a);
        passed &= expect(a.getAngularVelocity().length() > 0.1f, "Corner hit: box spins (omega=" + a.getAngularVelocity().length() + ")");
        passed &= expect(after <= before * 1.001f, "Corner hit e=1: no energy created (" + before + " -> " + after + ")");
        passed &= expect(after >= before * 0.99f, "Corner hit e=1: energy kept (" + before + " -> " + after + ")");
        report(passed, "Impulses (off-center hit, energy)");
    }

    // Bodies already moving apart: no impulse at all
    void testSeparatingContactIgnored() {
        boolean passed = true;
        SquareBody a = box(-10, 0, 0);
        SquareBody b = box(10, 0, 0);
        a.setVelocity(new Vector3D(-30, 0, 0));
        b.setVelocity(new Vector3D(30, 0, 0));

        ImpulseResolver res = new ImpulseResolver();
        res.resolveContacts(single(new Contact(a, b, new Point3D(0, 0, 0), new Vector3D(-1, 0, 0), 0.0f, 1.0f, 0.5f)));

        passed &= expect(res.lastActiveContacts == 0, "Separating: no impulse");
        passed &= expect(near(a.getVelocity().getX(), -30.0f, 1e-4f) && near(b.getVelocity().getX(), 30.0f, 1e-4f), "Separating: velocities unchanged");
        report(passed, "Impulses (separating contact ignored)");
    }

    // ---------- helpers ----------
    SquareBody box(float x, float y, float z) {
        return new SquareBody(new Point3D(x, y, z), new Quaternion(), 10.0f, 20);
    }

    CollisionData single(Contact c) {
        CollisionData data = new CollisionData();
        data.contacts.add(c);
        return data;
    }

    float kineticEnergy(RigidBody b) {
        return 0.5f * b.getMass() * b.getVelocity().lengthSquared() + b.getRotationalKineticEnergy();
    }

    boolean near(float a, float b, float tol) { return Math.abs(a - b) < tol; }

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
