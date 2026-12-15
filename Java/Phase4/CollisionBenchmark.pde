// ==========================================
// SAT vs. Linear Programming benchmark scene
// ------------------------------------------
// Two deterministic simulations use the same bodies, initial velocities and
// broad phase. Only the narrow-phase hull-vs-hull method differs.
// ==========================================

class CollisionBenchmarkWorld {
    CollisionMethod       method;
    ArrayList<RigidBody>  bodies = new ArrayList<RigidBody>();
    ForceRegistry         forces = new ForceRegistry();
    BroadPhase            broad  = new BroadPhase();
    CollisionDetector     detector;
    ContactResolver       resolver = new ContactResolver();
    CollisionData         contacts = new CollisionData();

    long   narrowPhaseNanoseconds = 0;
    long   narrowPhaseSamples     = 0;
    long   resolvedContacts       = 0;
    long   candidatePairs         = 0;

    CollisionBenchmarkWorld(CollisionMethod method) {
        this.method = method;
        detector = new CollisionDetector(method);
    }

    void reset(float laneCenter) {
        bodies.clear();
        forces.clear();
        broad = new BroadPhase();
        contacts.clear();
        narrowPhaseNanoseconds = 0;
        narrowPhaseSamples = 0;
        resolvedContacts = 0;
        candidatePairs = 0;

        broad.setWorldBounds(
            new Point3D(laneCenter - 330, 70, -180),
            new Point3D(laneCenter + 330, height - 80, 180)
        );

        createPair(laneCenter, 150, 0, new Vector3D(0, 0, 1), 0.10f,
                   new Vector3D(1, 0.8f, 0.2f).normalized(), 0.35f);
        createPair(laneCenter, 310, 1, new Vector3D(1, 2, 1).normalized(), 0.45f,
                   new Vector3D(0, 1, 1).normalized(), -0.25f);
        createPair(laneCenter, 470, 2, new Vector3D(1, 0, 0), 0.30f,
                   new Vector3D(0, 1, 0), 0.25f);
        createPair(laneCenter, 630, 3, new Vector3D(0, 0, 1), 0.20f,
                   new Vector3D(1, 1, 0).normalized(), 0.40f);
    }

    private void createPair(float laneCenter, float y, int kind,
                            Vector3D axisA, float angleA,
                            Vector3D axisB, float angleB) {
        Point3D posA = new Point3D(laneCenter - 21, y, 0);
        Point3D posB = new Point3D(laneCenter + 21, y, 0);
        Quaternion qa = new Quaternion(axisA, angleA);
        Quaternion qb = new Quaternion(axisB, angleB);
        RigidBody a;
        RigidBody b;

        if (kind == 1) {
            a = new cylenderBody(posA, qa, 12.0f, 20.0f, 58.0f, 1.0f, 3.0f, 1.5f);
            b = new SquareBody(posB, qb, 10.0f, 46, 38, 42);
        } else if (kind == 2) {
            a = new TriangleBody(posA, qa, 8.0f,
                0, -28, 0, -30, 22, 0, 30, 22, 0);
            b = new SquareBody(posB, qb, 10.0f, 44, 44, 44);
        } else {
            float size = kind == 3 ? 48.0f : 44.0f;
            a = new SquareBody(posA, qa, 10.0f, size);
            b = new SquareBody(posB, qb, 10.0f, size, size * 0.9f, size);
        }

        a.setVelocity(new Vector3D(38.0f, 0, 0));
        b.setVelocity(new Vector3D(-38.0f, 0, 0));
        a.setAngularVelocity(new Vector3D(0.05f, 0.35f, 0.1f));
        b.setAngularVelocity(new Vector3D(-0.08f, -0.2f, 0.15f));
        addBody(a);
        addBody(b);
    }

    private void addBody(RigidBody body) {
        body.setLinearDamping(1.0f);
        body.setAngularDamping(1.0f);
        bodies.add(body);
        broad.addBody(body);
    }

    void step(float dt) {
        integrateStep(bodies, forces, dt, IntegrationMode.VelocityVerlet);
        broad.update();

        long started = System.nanoTime();
        contacts = detector.narrowPhase(broad);
        narrowPhaseNanoseconds += System.nanoTime() - started;
        narrowPhaseSamples++;
        candidatePairs += broad.getPotentialContacts().size();
        resolvedContacts += contacts.contacts.size();
        resolver.resolveContacts(contacts);
    }

    float averageMicroseconds() {
        if (narrowPhaseSamples == 0) return 0.0f;
        return narrowPhaseNanoseconds / (1000.0f * narrowPhaseSamples);
    }

    float averageContacts() {
        if (narrowPhaseSamples == 0) return 0.0f;
        return resolvedContacts / (float) narrowPhaseSamples;
    }

    void draw() {
        for (RigidBody body : bodies) {
            body.draw();
            body.getCollisionHull().drawWireframe(body.getRotationMatrix());
        }
        for (Contact contact : contacts.contacts) {
            pushMatrix();
            translate(contact.point.getX(), contact.point.getY(), contact.point.getZ());
            noStroke();
            fill(method == CollisionMethod.SAT ? color(255, 210, 60) : color(80, 225, 255));
            sphere(4.0f);
            popMatrix();

            stroke(method == CollisionMethod.SAT ? color(255, 100, 70) : color(70, 180, 255));
            strokeWeight(2.0f);
            line(contact.point.getX(), contact.point.getY(), contact.point.getZ(),
                 contact.point.getX() + contact.normal.getX() * 24.0f,
                 contact.point.getY() + contact.normal.getY() * 24.0f,
                 contact.point.getZ() + contact.normal.getZ() * 24.0f);
        }
    }
}

CollisionBenchmarkWorld benchmarkSat;
CollisionBenchmarkWorld benchmarkLp;
boolean benchmarkPaused = false;
float   benchmarkAccumulator = 0.0f;
long    benchmarkLastNs = 0;
long    benchmarkStepCount = 0;

void initCollisionBenchmark() {
    benchmarkSat = new CollisionBenchmarkWorld(CollisionMethod.SAT);
    benchmarkLp = new CollisionBenchmarkWorld(CollisionMethod.LINEAR_PROGRAMMING);
    benchmarkSat.reset(width * 0.25f);
    benchmarkLp.reset(width * 0.75f);
    benchmarkPaused = false;
    benchmarkAccumulator = 0.0f;
    benchmarkLastNs = System.nanoTime();
    benchmarkStepCount = 0;
}

void resetCollisionBenchmark() {
    benchmarkSat.reset(width * 0.25f);
    benchmarkLp.reset(width * 0.75f);
    benchmarkAccumulator = 0.0f;
    benchmarkStepCount = 0;
}

void benchmarkPhysicsStep(float dt) {
    if ((benchmarkStepCount++ & 1L) == 0) {
        benchmarkSat.step(dt);
        benchmarkLp.step(dt);
    } else {
        benchmarkLp.step(dt);
        benchmarkSat.step(dt);
    }
}

void drawCollisionBenchmark() {
    long now = System.nanoTime();
    float frameTime = min((now - benchmarkLastNs) / 1.0e9f, PhysicsConstants.MAX_FRAME_TIME);
    benchmarkLastNs = now;

    if (!benchmarkPaused) {
        benchmarkAccumulator += frameTime;
        while (benchmarkAccumulator >= PhysicsConstants.FIXED_TIMESTEP) {
            benchmarkPhysicsStep(PhysicsConstants.FIXED_TIMESTEP);
            benchmarkAccumulator -= PhysicsConstants.FIXED_TIMESTEP;
        }
    }

    background(8, 12, 20);
    noLights();
    camera(width * 0.5f, height * 0.5f, 0.95f * height / tan(PI / 6.0f),
           width * 0.5f, height * 0.5f, 0,
           0, 1, 0);

    lights();
    benchmarkSat.draw();
    benchmarkLp.draw();

    noLights();
    hint(DISABLE_DEPTH_TEST);
    camera();
    stroke(255, 255, 255, 55);
    line(width * 0.5f, 0, width * 0.5f, height);

    fill(255, 210, 60);
    textAlign(CENTER, TOP);
    textSize(30);
    text("SAT", width * 0.25f, 24);
    fill(70, 190, 255);
    text("PROGRAMMATION LINÉAIRE", width * 0.75f, 24);

    drawBenchmarkStats(benchmarkSat, width * 0.25f, 66, color(255, 210, 60));
    drawBenchmarkStats(benchmarkLp, width * 0.75f, 66, color(70, 190, 255));

    fill(220);
    textAlign(CENTER, BOTTOM);
    textSize(16);
    text("[R] Recommencer   [P] Pause   [ESC] Menu principal", width * 0.5f, height - 20);
    btnBenchmarkBack.setBounds(width - 190, 14, 175, 44);
    btnBenchmarkBack.draw();
    hint(ENABLE_DEPTH_TEST);
}

void drawBenchmarkStats(CollisionBenchmarkWorld world, float centerX, float y, int c) {
    float satUs = benchmarkSat.averageMicroseconds();
    float lpUs = benchmarkLp.averageMicroseconds();
    float ratio = satUs > 0.0f ? lpUs / satUs : 0.0f;

    fill(c);
    textSize(18);
    textAlign(CENTER, TOP);
    text("Narrow phase : " + nf(world.averageMicroseconds(), 1, 2) + " µs / étape", centerX, y);

    fill(185);
    textSize(14);
    text("Contacts moyens : " + nf(world.averageContacts(), 1, 2)
       + "   |   paires candidates : " + world.candidatePairs
       + "   |   échantillons : " + world.narrowPhaseSamples, centerX, y + 28);
    text("LP / SAT : " + nf(ratio, 1, 2) + "x", centerX, y + 50);
}

void handleCollisionBenchmarkKey() {
    char k = Character.toLowerCase(key);
    if (k == 'p') benchmarkPaused = !benchmarkPaused;
    if (k == 'r') resetCollisionBenchmark();
}

void handleCollisionBenchmarkClick() {
    if (btnBenchmarkBack.isOver()) goToMainMenu();
}
