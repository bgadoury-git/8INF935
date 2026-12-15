// ==========================================
// Phase 4 scene: Collision Arena
// ------------------------------------------
// Many boxes fly inside a 3D arena; the k-d tree broad phase runs every physics step and can be shown at any time.
// ==========================================

// ---------- Parameters ----------
final int   ARENA_START_CUBES      = 256;       // bodies when the scene starts
final int   ARENA_BURST_CUBES      = 32;        // how many [N] adds
final int   ARENA_MAX_CUBES        = 4096;       // above this the oldest is removed
final float ARENA_LAUNCH_SPEED     = 450.0f;   // launch speed of a clicked body
final float ARENA_RANDOM_SPEED     = 220.0f;   // max speed of random bodies
final float ARENA_GRAVITY          = 180.0f;   // same as the phase 3 game

// ---------- state ----------
ArrayList<RigidBody> arenaBodies       = new ArrayList<RigidBody>();
ForceRegistry        arenaRegistry     = new ForceRegistry();
SwitchableGravity    arenaGravity      = new SwitchableGravity(new Vector3D(0, ARENA_GRAVITY, 0));
BroadPhase           broadPhase        = new BroadPhase();
CollisionDetector    collisionDetector = new CollisionDetector();
ImpulseResolver      impulseResolver   = new ImpulseResolver();
CollisionData        lastCollisionData = new CollisionData();
java.util.HashSet<RigidBody> arenaPairHighlight = new java.util.HashSet<RigidBody>();
java.util.HashSet<RigidBody> arenaPlaneHighlight = new java.util.HashSet<RigidBody>();

float   arenaAccum       = 0.0f;
float   arenaFps         = 0.0f;
float   arenaIntegrateMs = 0.0f;
float   arenaBroadMs     = 0.0f;
float   arenaNarrowMs    = 0.0f;
float   arenaResolveMs   = 0.0f;
long    arenaLastNs      = 0;
boolean arenaPaused      = false;
boolean arenaShowTree    = true;   // show the k-d tree
boolean arenaShowSpheres = true;    // show bounding spheres and pair lines
boolean arenaShowHulls   = true;    // show convex hulls and contact points
boolean arenaMixedShapes = true;    // spawn GraphBody/TriangleBody/cylenderBody + SquareBody
boolean arenaMinimalDisplay = false; // one colored point per body; skips non-essential draw calls
String  arenaInfo        = "Left click to launch a shape.";

// free camera
float arenaCamX, arenaCamY, arenaCamZ;
float arenaYaw, arenaPitch;

// ==========================================
// Switchable gravity ([G])
// ==========================================
class SwitchableGravity implements ForceGenerator {
    Vector3D gravity;
    boolean  enabled = false;

    SwitchableGravity(Vector3D gravity) {
        this.gravity = new Vector3D(gravity.getX(), gravity.getY(), gravity.getZ());
    }

    public void updateForce(RigidBody body, float dt) {
        if (!enabled || body.getInverseMass() <= 0.0f) return;
        body.addForce(gravity.mult(body.getMass()));   // F = m g at the center of mass
    }
}

// ==========================================
// Arena geometry (reuses the size functions of the phase 3 game)
// ==========================================
float arenaCX()    { return width * 0.5f; }
float arenaCY()    { return 0.5f * (getCeilingY() + getGroundY()); }
float arenaHalfH() { return 0.5f * (getGroundY() - getCeilingY()); }

// ==========================================
// Initialization
// ==========================================
void initArena() {
    arenaBodies.clear();
    arenaRegistry.clear();
    arenaImpacts.clear();
    broadPhase = new BroadPhase();
    arenaGravity.enabled = false;
    arenaPaused = false;
    arenaAccum  = 0.0f;
    arenaFps    = 0.0f;
    arenaIntegrateMs = 0.0f;
    arenaBroadMs     = 0.0f;
    arenaNarrowMs    = 0.0f;
    arenaResolveMs   = 0.0f;
    keyW = false; keyA = false; keyS = false; keyD = false; keySpace = false; keyShift = false;

    float cx = arenaCX(), hw = getArenaHalfWidth(), hd = getArenaHalfDepth();
    float gnd = getGroundY(), ceil = getCeilingY();

    // Root region = the arena box
    broadPhase.setWorldBounds(new Point3D(cx - hw, ceil, -hd), new Point3D(cx + hw, gnd, hd));

    // Six walls, normals pointing inside; tag is a name for now, should swap in the Plane objects
    broadPhase.addPlane(new Vector3D(0, -1, 0), new Point3D(cx, gnd, 0),   "floor");
    broadPhase.addPlane(new Vector3D(0,  1, 0), new Point3D(cx, ceil, 0),  "ceiling");
    broadPhase.addPlane(new Vector3D(1,  0, 0), new Point3D(cx - hw, 0, 0), "left wall");
    broadPhase.addPlane(new Vector3D(-1, 0, 0), new Point3D(cx + hw, 0, 0), "right wall");
    broadPhase.addPlane(new Vector3D(0,  0, 1), new Point3D(0, 0, -hd),    "back wall");
    broadPhase.addPlane(new Vector3D(0,  0, -1), new Point3D(0, 0, hd),    "front wall");

    for (int i = 0; i < ARENA_START_CUBES; i++) spawnRandomArenaBody();

    lastCollisionData.clear();
    arenaSetupCamera();
    broadPhase.update();   // So the first frame already has a tree to draw
    arenaInfo   = "Left click to launch a shape.";
    arenaLastNs = System.nanoTime();
}

// Camera in front of the arena, far enough to see all of it
void arenaSetupCamera() {
    float fovHalf = PI / 6.0f;                      // Processing fov = 60° / default fov = 60°
    float aspect  = (float) width / (float) height;
    float needV   = arenaHalfH() / tan(fovHalf);
    float needH   = getArenaHalfWidth() / (tan(fovHalf) * aspect);
    float dist    = 1.15f * max(needV, needH);

    arenaCamX = arenaCX();
    arenaCamY = arenaCY() - 0.3f * arenaHalfH();   // A bit higher (y points down)
    arenaCamZ = getArenaHalfDepth() + dist;

    // Look at the arena center
    arenaYaw   = 0.0f;
    arenaPitch = atan2(arenaCY() - arenaCamY, arenaCamZ);
}

// ==========================================
// Spawning and removing boxes
// ==========================================
Vector3D arenaRandomUnitVector() {
    Vector3D v;
    do {
        v = new Vector3D(random(-1, 1), random(-1, 1), random(-1, 1));
    } while (v.lengthSquared() < 1e-3f || v.lengthSquared() > 1.0f);   // Uniform inside the unit ball
    return v.normalized();
}

RigidBody makeArenaBody(Point3D pos, Vector3D vel) {
    Quaternion q = new Quaternion(arenaRandomUnitVector(), random(TWO_PI));
    RigidBody body;
    int kind = arenaMixedShapes ? int(random(4)) : 0;

    switch (kind) {
        case 1: {
            float r = random(24, 38);
            body = new TriangleBody(pos, q, 10.0f,
                0.0f, -r, 0.0f, -r, r * 0.8f, 0.0f, r, r * 0.8f, 0.0f,
                2.5f, 1.0f, 1.0f);
            break;
        }
        case 2: {
            body = new cylenderBody(pos, q, 12.0f, random(16, 26), random(36, 62), 1.0f, 3.0f, 1.5f);
            break;
        }
        case 3: {
            GraphShapePattern[] pats = GraphShapePattern.values();
            GraphShapePattern pat = pats[int(random(pats.length))];
            int nodes = int(random(10, 20));
            Vector3D skew = new Vector3D(random(-0.8f, 0.8f), random(-0.8f, 0.8f), random(-0.8f, 0.8f));
            GraphBody gb = new GraphBody(pos, q, 15.0f, nodes, pat, random(24, 36), 0.15f, skew);
            gb.nodeHitRadius = 8.0f;
            body = gb;
            break;
        }
        case 0:
        default: {
            float size = random(25, 55);
            body = new SquareBody(pos, q, 10.0f, size);
            break;
        }
    }

    body.setLinearDamping(1.0f);    // Damping factor 1^dt = 1: no speed loss
    body.setAngularDamping(0.95f);  // Spin slowly decays
    body.setVelocity(vel);
    body.setAngularVelocity(arenaRandomUnitVector().mult(random(0.5f, 2.5f)));
    return body;
}

void addArenaBody(RigidBody body) {
    if (arenaBodies.size() >= ARENA_MAX_CUBES) removeArenaBody(arenaBodies.get(0));
    arenaBodies.add(body);
    arenaRegistry.add(body, arenaGravity);
    broadPhase.addBody(body);   // Attaches body.getCollisionHull() as primitive
}

void removeArenaBody(RigidBody body) {
    arenaBodies.remove(body);
    arenaRegistry.removeBody(body);
    broadPhase.removeBody(body);
}

void spawnRandomArenaBody() {
    float cx = arenaCX(), hw = getArenaHalfWidth(), hd = getArenaHalfDepth();
    float m = 70.0f;   // Keep away from the walls
    Point3D pos = new Point3D(random(cx - hw + m, cx + hw - m),
                              random(getCeilingY() + m, getGroundY() - m),
                              random(-hd + m, hd - m));
    Vector3D vel = arenaRandomUnitVector().mult(random(0.4f, 1.0f) * ARENA_RANDOM_SPEED);
    addArenaBody(makeArenaBody(pos, vel));
}

// Launch a body from the camera toward the mouse (same ray math as the phase 3 gameShootRay)
void launchArenaBody(float mx, float my) {
    Vector3D forward = arenaForward();
    Vector3D right   = forward.cross(new Vector3D(0, 1, 0)).normalized();
    Vector3D camUp   = right.cross(forward).normalized();

    float halfH = tan(PI / 6.0f);
    float halfW = halfH * (float) width / (float) height;
    float ndcX  = (2.0f * mx / width)  - 1.0f;
    float ndcY  = (2.0f * my / height) - 1.0f;
    Vector3D dir = forward.add(right.mult(ndcX * halfW)).add(camUp.mult(ndcY * halfH)).normalized();

    Point3D start = new Point3D(arenaCamX, arenaCamY, arenaCamZ).add(dir.mult(60.0f));
    RigidBody spawned = makeArenaBody(start, dir.mult(ARENA_LAUNCH_SPEED));
    addArenaBody(spawned);
    broadPhase.update();   // The new body shows up even while paused
    arenaInfo = "Launched " + spawned.getClass().getSimpleName() + " (#" + arenaBodies.size() + ")";
}

// Remove bodies that flew too far away
void removeEscapedArenaBodies() {
    float cx = arenaCX(), cy = arenaCY();
    float limit = 4.0f * max(getArenaHalfWidth(), max(getArenaHalfDepth(), arenaHalfH()));
    for (int i = arenaBodies.size() - 1; i >= 0; i--) {
        Point3D p = arenaBodies.get(i).getPosition();
        if (abs(p.getX() - cx) > limit || abs(p.getY() - cy) > limit || abs(p.getZ()) > limit) {
            removeArenaBody(arenaBodies.get(i));
        }
    }
}

// ==========================================
// One physics step (fixed timestep)
// ==========================================
void arenaPhysicsStep(float dt) {
    // Integrate: every body moves
    long integrateStart = System.nanoTime();
    integrateStep(arenaBodies, arenaRegistry, dt, IntegrationMode.VelocityVerlet);
    arenaIntegrateMs = lerp(arenaIntegrateMs, (System.nanoTime() - integrateStart) / 1.0e6f, 0.1f);

    // Broad phase: k-d tree + bounding spheres
    long broadStart = System.nanoTime();
    broadPhase.update();
    arenaBroadMs = lerp(arenaBroadMs, (System.nanoTime() - broadStart) / 1.0e6f, 0.1f);

    // Narrow phase (asymmetric convex-hull SAT + plane projection) & impulse resolution
    long narrowStart = System.nanoTime();
    lastCollisionData = collisionDetector.narrowPhase(broadPhase);
    arenaNarrowMs = lerp(arenaNarrowMs, (System.nanoTime() - narrowStart) / 1.0e6f, 0.1f);
    long resolveStart = System.nanoTime();
    impulseResolver.resolveContacts(lastCollisionData);   // Impulses.pde
    arenaResolveMs = lerp(arenaResolveMs, (System.nanoTime() - resolveStart) / 1.0e6f, 0.1f);
    recordArenaImpacts(dt);                               // ImpulseView.pde

    removeEscapedArenaBodies();
}

// ==========================================
// Every frame
// ==========================================
void drawArena() {
    long  now       = System.nanoTime();
    float rawFrameTime = (now - arenaLastNs) / 1.0e9f;
    float frameTime = min(rawFrameTime, PhysicsConstants.MAX_FRAME_TIME);
    if (rawFrameTime > 0.0f) {
        float currentFps = 1.0f / rawFrameTime;
        arenaFps = (arenaFps <= 0.0f) ? currentFps : lerp(arenaFps, currentFps, 0.1f);
    }
    arenaLastNs = now;

    // Fixed-timestep physics (0..N steps per frame)
    if (!arenaPaused) {
        arenaAccum += frameTime;
        while (arenaAccum >= PhysicsConstants.FIXED_TIMESTEP) {
            arenaPhysicsStep(PhysicsConstants.FIXED_TIMESTEP);
            arenaAccum -= PhysicsConstants.FIXED_TIMESTEP;
        }
    }

    arenaUpdateCamera(frameTime);

    // ---- 3D rendering ----
    background(10, 15, 25);
    Vector3D f = arenaForward();
    camera(arenaCamX, arenaCamY, arenaCamZ,
           arenaCamX + f.getX() * 500.0f, arenaCamY + f.getY() * 500.0f, arenaCamZ + f.getZ() * 500.0f,
           0, 1, 0);

    if (arenaMinimalDisplay) {
        drawArenaBodiesMinimal();
        noLights();
    } else {
        lights();
        for (RigidBody b : arenaBodies) b.draw();
        noLights();
    }
    drawArenaFrame();
    if (arenaMinimalDisplay) {
        if (arenaShowTree) broadPhase.drawDebug(true, false);
    } else {
        broadPhase.drawDebug(arenaShowTree, arenaShowSpheres);   // Broad-phase visualization
        if (arenaShowHulls) {
            drawArenaHullsAndContacts();
            drawArenaImpulses();   // ImpulseView.pde
        }
    }

    drawArenaHUD();
}

void drawArenaBodiesMinimal() {
    arenaPairHighlight.clear();
    arenaPlaneHighlight.clear();
    for (PotentialContact contact : broadPhase.getPotentialContacts()) {
        arenaPairHighlight.add(contact.bodyA);
        arenaPairHighlight.add(contact.bodyB);
    }
    for (PotentialPlaneContact contact : broadPhase.getPlaneContacts()) {
        arenaPlaneHighlight.add(contact.body);
    }

    strokeWeight(5.0f);
    beginShape(POINTS);
    for (RigidBody body : arenaBodies) {
        if (arenaPairHighlight.contains(body)) stroke(255, 40, 200);
        else if (arenaPlaneHighlight.contains(body)) stroke(255, 170, 40);
        else stroke(190, 255, 90);
        Point3D p = body.getPosition();
        vertex(p.getX(), p.getY(), p.getZ());
    }
    endShape();
}

void drawArenaHullsAndContacts() {
    for (RigidBody b : arenaBodies) {
        b.getCollisionHull().drawWireframe(b.getRotationMatrix());
    }
    if (lastCollisionData == null) return;
    for (Contact c : lastCollisionData.contacts) {
        pushMatrix();
        translate(c.point.getX(), c.point.getY(), c.point.getZ());
        noStroke();
        fill(255, 240, 60);
        sphereDetail(6);
        sphere(3.5f);
        popMatrix();

        // Red: contact normal (always the same length). The impulses are drawn by drawArenaImpulses()
        stroke(255, 80, 80);
        strokeWeight(2.0f);
        line(c.point.getX(), c.point.getY(), c.point.getZ(),
             c.point.getX() + c.normal.getX() * 22.0f,
             c.point.getY() + c.normal.getY() * 22.0f,
             c.point.getZ() + c.normal.getZ() * 22.0f);
    }
}

// Arena: floor grid + 12 edges (no solid walls so the k-d tree stays visible)
void drawArenaFrame() {
    float cx = arenaCX(), hw = getArenaHalfWidth(), hd = getArenaHalfDepth();
    float gnd = getGroundY(), ceil = getCeilingY();
    float minX = cx - hw, maxX = cx + hw;

    stroke(0, 220, 160, 70);
    strokeWeight(1);
    for (int i = 0; i <= 8; i++) {
        float x = lerp(minX, maxX, i / 8.0f);
        float z = lerp(-hd, hd, i / 8.0f);
        line(x, gnd, -hd, x, gnd, hd);
        line(minX, gnd, z, maxX, gnd, z);
    }

    pushMatrix();
    translate(cx, 0.5f * (gnd + ceil), 0);
    noFill();
    stroke(0, 255, 200, 200);
    strokeWeight(2.0f);
    box(2 * hw, gnd - ceil, 2 * hd);
    popMatrix();
}

// ==========================================
// Camera
// ==========================================
Vector3D arenaForward() {
    float cosP = cos(arenaPitch);
    return new Vector3D(sin(arenaYaw) * cosP, sin(arenaPitch), -cos(arenaYaw) * cosP).normalized();
}

void arenaUpdateCamera(float frameTime) {
    float    speed = 600.0f * frameTime;
    Vector3D fwd   = arenaForward();
    Vector3D right = new Vector3D(cos(arenaYaw), 0, sin(arenaYaw));

    if (keyW) { arenaCamX += fwd.getX() * speed;   arenaCamY += fwd.getY() * speed;   arenaCamZ += fwd.getZ() * speed; }
    if (keyS) { arenaCamX -= fwd.getX() * speed;   arenaCamY -= fwd.getY() * speed;   arenaCamZ -= fwd.getZ() * speed; }
    if (keyA) { arenaCamX -= right.getX() * speed; arenaCamZ -= right.getZ() * speed; }
    if (keyD) { arenaCamX += right.getX() * speed; arenaCamZ += right.getZ() * speed; }
    if (keySpace) arenaCamY -= speed;   // 上（y 向下）/ up (y points down)
    if (keyShift) arenaCamY += speed;

    // The camera may leave the arena, but not get lost
    float lim = 4.0f * max(getArenaHalfWidth(), max(getArenaHalfDepth(), arenaHalfH()));
    arenaCamX = constrain(arenaCamX, arenaCX() - lim, arenaCX() + lim);
    arenaCamY = constrain(arenaCamY, arenaCY() - lim, arenaCY() + lim);
    arenaCamZ = constrain(arenaCamZ, -lim, lim);
}

// ==========================================
// HUD (2D overlay)
// ==========================================
void drawArenaHUD() {
    hint(DISABLE_DEPTH_TEST);
    camera();
    noLights();

    noStroke();
    fill(0, 0, 0, 185);
    rect(0, 0, width, 168);

    textAlign(LEFT, TOP);
    fill(255);
    textSize(19);
    String narrowMethod = (collisionDetector.method == CollisionMethod.SAT) ? "SAT" : "programmation linéaire";
    String title = "Collision Arena  —  broad phase: k-d tree | narrow phase: " + narrowMethod;
    text(title, 18, 10);
    float titleWidth = textWidth(title);
    fill(60, 230, 255);
    textSize(15);
    text(impulseResolver.getStatsString(), 18 + titleWidth + 30, 13);

    fill(255, 220, 80);
    textSize(15);
    int contactCount = (lastCollisionData != null) ? lastCollisionData.contacts.size() : 0;
    text(broadPhase.getStatsString() + " | contacts " + contactCount, 18, 38);

    fill(140, 220, 255);
    text("Bodies " + arenaBodies.size() + "/" + ARENA_MAX_CUBES
       + "   |   FPS " + nf(arenaFps, 1, 0)
       + "   |   Display " + (arenaMinimalDisplay ? "MINIMAL" : "DETAILED")
       + "   |   CPU/step: integrate " + nf(arenaIntegrateMs, 1, 2)
       + " ms, broad " + nf(arenaBroadMs, 1, 2)
       + " ms, narrow " + nf(arenaNarrowMs, 1, 2)
       + " ms, resolve " + nf(arenaResolveMs, 1, 2) + " ms"
       + "   |   Shapes: " + (arenaMixedShapes ? "Mixed" : "Boxes only")
       + "   |   Gravity " + (arenaGravity.enabled ? "ON" : "OFF")
       + (arenaPaused ? "   |   PAUSED" : "")
       + "   |   " + arenaInfo, 18, 60);

    fill(170);
    textSize(14);
    text("[Left Click] Launch shape   [N] +" + ARENA_BURST_CUBES + " shapes   [C] Clear   [G] Gravity   [P] Pause   [O] Mixed/Boxes", 18, 86);
    text("[K] Tree   [B] Spheres   [H] Hulls   [X] Minimal/Detailed   [L] SAT/LP   [M] Split   [V] Reset view", 18, 106);
    text("[W/S] Move   [A/D] Strafe   [Space/Shift] Up/Down   [Right Drag] Look   [ESC] Menu", 18, 126);

    // Legend
    float lx = 18, ly = 146;
    lx = drawLegendItem(lx, ly, color(255, 70, 70),   "x split");
    lx = drawLegendItem(lx, ly, color(70, 255, 70),   "y split");
    lx = drawLegendItem(lx, ly, color(70, 70, 255),   "z split");
    lx = drawLegendItem(lx, ly, color(255, 40, 200),  "may hit another box (+ line)");
    lx = drawLegendItem(lx, ly, color(255, 170, 40),  "may hit a wall");
    lx = drawLegendItem(lx, ly, color(190, 255, 90),  "clear");
    lx = drawLegendItem(lx, ly, color(60, 230, 255),  "impulse j n");

    btnArenaBack.setBounds(width - 190, 14, 175, 44);
    btnArenaBack.draw();
    hint(ENABLE_DEPTH_TEST);
}

float drawLegendItem(float x, float y, int c, String label) {
    noStroke();
    fill(c);
    rect(x, y + 2, 12, 12);
    fill(200);
    textSize(13);
    textAlign(LEFT, TOP);
    text(label, x + 17, y);
    return x + 17 + textWidth(label) + 22;
}

// ==========================================
// Input
// ==========================================
void handleArenaClick() {
    if (btnArenaBack.isOver()) { goToMainMenu(); return; }
    if (mouseButton == LEFT) launchArenaBody(mouseX, mouseY);
}

void handleArenaMouseDragged() {
    if (mouseButton == RIGHT) {
        float s = 0.005f;
        arenaYaw   += (mouseX - pmouseX) * s;
        arenaPitch += (mouseY - pmouseY) * s;
        arenaPitch  = constrain(arenaPitch, -1.35f, 1.35f);
    }
}

void handleArenaKey() {
    char k = Character.toLowerCase(key);
    if (k == 'w') keyW = true;
    if (k == 'a') keyA = true;
    if (k == 's') keyS = true;
    if (k == 'd') keyD = true;
    if (k == ' ') keySpace = true;
    if (keyCode == SHIFT) keyShift = true;

    if (k == 'n') {
        for (int i = 0; i < ARENA_BURST_CUBES; i++) spawnRandomArenaBody();
        broadPhase.update();
        arenaInfo = "Spawned " + ARENA_BURST_CUBES + " bodies";
    }
    if (k == 'c') {
        while (!arenaBodies.isEmpty()) removeArenaBody(arenaBodies.get(0));
        lastCollisionData.clear();
        broadPhase.update();
        arenaInfo = "Cleared all bodies";
    }
    if (k == 'g') {
        arenaGravity.enabled = !arenaGravity.enabled;
        arenaInfo = "Gravity " + (arenaGravity.enabled ? "ON" : "OFF");
    }
    if (k == 'p') arenaPaused = !arenaPaused;
    if (k == 'o') {
        arenaMixedShapes = !arenaMixedShapes;
        arenaInfo = "Shape mode: " + (arenaMixedShapes ? "Mixed (all RigidBody types)" : "Boxes only");
    }
    if (k == 'k') arenaShowTree    = !arenaShowTree;
    if (k == 'b') arenaShowSpheres = !arenaShowSpheres;
    if (k == 'h') arenaShowHulls   = !arenaShowHulls;
    if (k == 'x') {
        arenaMinimalDisplay = !arenaMinimalDisplay;
        arenaInfo = "Display: " + (arenaMinimalDisplay ? "minimal" : "detailed");
    }
    if (k == 'l') {
        collisionDetector.method = (collisionDetector.method == CollisionMethod.SAT)
            ? CollisionMethod.LINEAR_PROGRAMMING
            : CollisionMethod.SAT;
        arenaInfo = "Collision method: " + collisionDetector.method;
    }
    if (k == 'm') {
        broadPhase.tree.useMedianSplit = !broadPhase.tree.useMedianSplit;
        broadPhase.update();   // Rebuild right away with the new split rule
        arenaInfo = "Split: " + (broadPhase.tree.useMedianSplit ? "median" : "midpoint");
    }
    if (k == 'v') arenaSetupCamera();
}

void handleArenaKeyReleased() {
    char k = Character.toLowerCase(key);
    if (k == 'w') keyW = false;
    if (k == 'a') keyA = false;
    if (k == 's') keyS = false;
    if (k == 'd') keyD = false;
    if (k == ' ') keySpace = false;
    if (keyCode == SHIFT) keyShift = false;
}
