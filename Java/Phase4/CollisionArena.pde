// ==========================================
// Phase 4 scene: Collision Arena
// ------------------------------------------
// Many boxes fly inside a 3D arena; the k-d tree broad phase runs every physics step and can be shown at any time.
// ==========================================

// ---------- Parameters ----------
final int   ARENA_START_CUBES      = 16;       // boxes when the scene starts
final int   ARENA_BURST_CUBES      = 8;        // how many [N] adds
final int   ARENA_MAX_CUBES        = 60;       // above this the oldest is removed
final float ARENA_LAUNCH_SPEED     = 450.0f;   // launch speed of a clicked box
final float ARENA_RANDOM_SPEED     = 220.0f;   // max speed of random boxes
final float ARENA_GRAVITY          = 180.0f;   // same as the phase 3 game
final float ARENA_TEMP_RESTITUTION = 0.9f;     // restitution of the temporary wall bounce

// ---------- state ----------
ArrayList<RigidBody> arenaBodies   = new ArrayList<RigidBody>();
ForceRegistry        arenaRegistry = new ForceRegistry();
SwitchableGravity    arenaGravity  = new SwitchableGravity(new Vector3D(0, ARENA_GRAVITY, 0));
BroadPhase           broadPhase    = new BroadPhase();

float   arenaAccum          = 0.0f;
long    arenaLastNs         = 0;
boolean arenaPaused         = false;
boolean arenaShowTree       = true;    // show the k-d tree
boolean arenaShowSpheres    = true;    // show bounding spheres and pair lines
boolean arenaTempWallBounce = true;    // temporary wall bounce
String  arenaInfo           = "Left click to launch a box.";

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
    broadPhase = new BroadPhase();
    arenaGravity.enabled = false;
    arenaPaused = false;
    arenaAccum  = 0.0f;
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

    for (int i = 0; i < ARENA_START_CUBES; i++) spawnRandomArenaCube();

    arenaSetupCamera();
    broadPhase.update();   // So the first frame already has a tree to draw
    arenaInfo   = "Left click to launch a box.";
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

SquareBody makeArenaCube(Point3D pos, Vector3D vel) {
    float size = random(25, 55);
    Quaternion q = new Quaternion(arenaRandomUnitVector(), random(TWO_PI));
    SquareBody box = new SquareBody(pos, q, 10.0f, size);
    box.setLinearDamping(1.0f);    // Damping factor 1^dt = 1: no speed loss
    box.setAngularDamping(0.9f);   // Spin slowly decays
    box.setVelocity(vel);
    box.setAngularVelocity(arenaRandomUnitVector().mult(random(0.5f, 3.0f)));
    return box;
}

void addArenaCube(SquareBody box) {
    if (arenaBodies.size() >= ARENA_MAX_CUBES) removeArenaCube(arenaBodies.get(0));
    arenaBodies.add(box);
    arenaRegistry.add(box, arenaGravity);
    broadPhase.addBody(box, null);   // Null: pass the Box primitive once it exists
}

void removeArenaCube(RigidBody body) {
    arenaBodies.remove(body);
    arenaRegistry.removeBody(body);
    broadPhase.removeBody(body);
}

void spawnRandomArenaCube() {
    float cx = arenaCX(), hw = getArenaHalfWidth(), hd = getArenaHalfDepth();
    float m = 70.0f;   // Keep away from the walls
    Point3D pos = new Point3D(random(cx - hw + m, cx + hw - m),
                              random(getCeilingY() + m, getGroundY() - m),
                              random(-hd + m, hd - m));
    Vector3D vel = arenaRandomUnitVector().mult(random(0.4f, 1.0f) * ARENA_RANDOM_SPEED);
    addArenaCube(makeArenaCube(pos, vel));
}

// Launch a box from the camera toward the mouse (same ray math as the phase 3 gameShootRay)
void launchArenaCube(float mx, float my) {
    Vector3D forward = arenaForward();
    Vector3D right   = forward.cross(new Vector3D(0, 1, 0)).normalized();
    Vector3D camUp   = right.cross(forward).normalized();

    float halfH = tan(PI / 6.0f);
    float halfW = halfH * (float) width / (float) height;
    float ndcX  = (2.0f * mx / width)  - 1.0f;
    float ndcY  = (2.0f * my / height) - 1.0f;
    Vector3D dir = forward.add(right.mult(ndcX * halfW)).add(camUp.mult(ndcY * halfH)).normalized();

    Point3D start = new Point3D(arenaCamX, arenaCamY, arenaCamZ).add(dir.mult(60.0f));
    addArenaCube(makeArenaCube(start, dir.mult(ARENA_LAUNCH_SPEED)));
    broadPhase.update();   // The new box shows up even while paused
    arenaInfo = "Launched box #" + arenaBodies.size();
}

// Remove boxes that flew too far away (when the temporary wall bounce is off)
void removeEscapedArenaCubes() {
    float cx = arenaCX(), cy = arenaCY();
    float limit = 4.0f * max(getArenaHalfWidth(), max(getArenaHalfDepth(), arenaHalfH()));
    for (int i = arenaBodies.size() - 1; i >= 0; i--) {
        Point3D p = arenaBodies.get(i).getPosition();
        if (abs(p.getX() - cx) > limit || abs(p.getY() - cy) > limit || abs(p.getZ()) > limit) {
            removeArenaCube(arenaBodies.get(i));
        }
    }
}

// ==========================================
// One physics step (fixed timestep)
// ==========================================
void arenaPhysicsStep(float dt) {
    // Integrate: every box moves
    integrateStep(arenaBodies, arenaRegistry, dt, IntegrationMode.VelocityVerlet);

    // Broad phase: k-d tree + bounding spheres
    broadPhase.update();

    // Narrow phase: read broadPhase.getPotentialContacts() and getPlaneContacts(), produce Contact / CollisionData
    // Resolution: apply an impulse for each Contact (chapter 6)
    //   e.g.  CollisionData data = narrowPhase(broadPhase);  resolveContacts(data, dt);
    // once that is plugged in, delete the temporary line below
    if (arenaTempWallBounce) arenaTempResolvePlanes();

    removeEscapedArenaCubes();
}

// ==========================================
// TEMPORARY: keeps boxes inside the arena until the box–plane narrow phase exists
// ------------------------------------------
// Uses the bounding sphere itself as the collider (not exact: boxes bounce a little before the wall).
// Boxes do NOT react to each other: they pass through, and the broad phase only flags them.
// ==========================================
void arenaTempResolvePlanes() {
    for (PotentialPlaneContact pc : broadPhase.getPlaneContacts()) {
        BoundingSphere s = broadPhase.getSphere(pc.body);
        if (s == null) continue;
        Vector3D n   = pc.plane.normal;
        float    pen = s.radius - s.signedDistanceToPlane(pc.plane);   // Penetration = r − t
        if (pen <= 0.0f) continue;

        // Push out along the normal
        Point3D p = pc.body.getPosition();
        pc.body.setPosition(new Point3D(p.getX() + n.getX() * pen, p.getY() + n.getY() * pen, p.getZ() + n.getZ() * pen));

        // Infinite-mass wall: j = −(1 + e) (v·n) m, only when moving toward the wall
        float vn = pc.body.getVelocity().dot(n);
        if (vn < 0.0f) {
            pc.body.applyImpulse(n.mult(-(1.0f + ARENA_TEMP_RESTITUTION) * vn * pc.body.getMass()));
        }
    }
}

// ==========================================
// Every frame
// ==========================================
void drawArena() {
    long  now       = System.nanoTime();
    float frameTime = min((now - arenaLastNs) / 1.0e9f, PhysicsConstants.MAX_FRAME_TIME);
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

    lights();
    for (RigidBody b : arenaBodies) b.draw();

    noLights();
    drawArenaFrame();
    broadPhase.drawDebug(arenaShowTree, arenaShowSpheres);   // Broad-phase visualization

    drawArenaHUD();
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
    text("Collision Arena  —  broad phase: k-d tree + bounding spheres", 18, 10);

    fill(255, 220, 80);
    textSize(15);
    text(broadPhase.getStatsString(), 18, 38);

    fill(140, 220, 255);
    text("Boxes " + arenaBodies.size() + "/" + ARENA_MAX_CUBES
       + "   |   Gravity " + (arenaGravity.enabled ? "ON" : "OFF")
       + "   |   Temp wall bounce " + (arenaTempWallBounce ? "ON" : "OFF")
       + (arenaPaused ? "   |   PAUSED" : "")
       + "   |   " + arenaInfo, 18, 60);

    fill(170);
    textSize(14);
    text("[Left Click] Launch box   [N] +" + ARENA_BURST_CUBES + " boxes   [C] Clear   [G] Gravity   [P] Pause   [T] Temp wall bounce", 18, 86);
    text("[K] k-d tree   [B] Bounding spheres   [M] Median/Midpoint split   [V] Reset view", 18, 106);
    text("[W/S] Move   [A/D] Strafe   [Space/Shift] Up/Down   [Right Drag] Look   [ESC] Menu", 18, 126);

    // Legend
    float lx = 18, ly = 146;
    lx = drawLegendItem(lx, ly, color(255, 70, 70),   "x split");
    lx = drawLegendItem(lx, ly, color(70, 255, 70),   "y split");
    lx = drawLegendItem(lx, ly, color(70, 70, 255),   "z split");
    lx = drawLegendItem(lx, ly, color(255, 40, 200),  "may hit another box (+ line)");
    lx = drawLegendItem(lx, ly, color(255, 170, 40),  "may hit a wall");
    lx = drawLegendItem(lx, ly, color(190, 255, 90),  "clear");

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
    if (mouseButton == LEFT) launchArenaCube(mouseX, mouseY);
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
        for (int i = 0; i < ARENA_BURST_CUBES; i++) spawnRandomArenaCube();
        broadPhase.update();
        arenaInfo = "Spawned " + ARENA_BURST_CUBES + " boxes";
    }
    if (k == 'c') {
        while (!arenaBodies.isEmpty()) removeArenaCube(arenaBodies.get(0));
        broadPhase.update();
        arenaInfo = "Cleared all boxes";
    }
    if (k == 'g') {
        arenaGravity.enabled = !arenaGravity.enabled;
        arenaInfo = "Gravity " + (arenaGravity.enabled ? "ON" : "OFF");
    }
    if (k == 'p') arenaPaused = !arenaPaused;
    if (k == 't') {
        arenaTempWallBounce = !arenaTempWallBounce;
        arenaInfo = "Temp wall bounce " + (arenaTempWallBounce ? "ON" : "OFF (boxes can escape)");
    }
    if (k == 'k') arenaShowTree    = !arenaShowTree;
    if (k == 'b') arenaShowSpheres = !arenaShowSpheres;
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
