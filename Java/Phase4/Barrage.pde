// ==========================================
// Phase 4 game: BARRAGE
// ------------------------------------------
// Enemy crates are lobbed from the back of the arena toward the player's base.
// The player fires crates to intercept them in mid-air.
//
// Everything goes through the Phase 4 pipeline, once per fixed physics step:
//   integrateStep (Phase 3 rigid bodies, rotation)
//   -> BroadPhase (bounding spheres + k-d tree, a BSP tree with axis-aligned planes)
//   -> CollisionDetector.narrowPhase (hull vs hull SAT/LP, box vs plane)
//   -> ImpulseResolver (sequential impulses, Impulses.pde)
// The game logic only READS the contacts produced by the narrow phase:
//   enemy/player body contact  -> interception (+ score)
//   body/floor contact         -> landing (life lost if inside the base zone)
// ==========================================

// ---------- Parameters ----------
final int   BARRAGE_LIVES            = 5;
final float BARRAGE_GRAVITY          = 180.0f;   // same g as the Phase 3 game and the arena
final float BARRAGE_SHOT_SPEED       = 950.0f;   // player crate launch speed (px/s)
final float BARRAGE_SHOT_COOLDOWN    = 0.22f;    // seconds between two shots
final float BARRAGE_PLAYER_SIZE      = 30.0f;
final float BARRAGE_PLAYER_MASS      = 14.0f;    // a bit denser than enemies: a hit deflects them clearly
final float BARRAGE_ENEMY_MASS       = 10.0f;
final int   BARRAGE_MAX_FLOOR_HITS   = 3;        // crate removed after this many bounces
final float BARRAGE_MAX_AGE          = 14.0f;    // seconds, safety removal
final float BARRAGE_SLOWMO_SCALE     = 0.25f;
final float BARRAGE_SLOWMO_DURATION  = 0.45f;    // real seconds
final float BARRAGE_ZONE_FRACTION    = 0.45f;    // front part of the floor that is the base zone

// ---------- One crate of the game ----------
class BarrageCrate {
    SquareBody body;
    boolean    enemy;
    boolean    intercepted   = false;   // enemy hit by a player crate
    boolean    landed        = false;   // first floor touch already processed
    boolean    touchingFloor = false;   // floor contact during the previous step
    int        floorHits     = 0;
    float      age           = 0.0f;
    Point3D    target;                  // aimed landing point (enemies only)

    BarrageCrate(SquareBody body, boolean enemy) {
        this.body  = body;
        this.enemy = enemy;
    }
}

// ---------- Small visual particle (no physics, display only) ----------
class BarrageSpark {
    float x, y, z, vx, vy, vz, life, maxLife;
    int   c;

    BarrageSpark(float x, float y, float z, int c) {
        this.x = x; this.y = y; this.z = z; this.c = c;
        float a = random(TWO_PI), b = random(-HALF_PI, HALF_PI), s = random(80, 320);
        vx = s * cos(a) * cos(b);
        vy = s * sin(b) - 120.0f;
        vz = s * sin(a) * cos(b);
        maxLife = life = random(0.4f, 0.9f);
    }

    void update(float dt) {
        vy += BARRAGE_GRAVITY * dt;
        x += vx * dt; y += vy * dt; z += vz * dt;
        life -= dt;
    }
}

// ---------- State ----------
ArrayList<BarrageCrate>  barrageCrates   = new ArrayList<BarrageCrate>();
java.util.HashMap<RigidBody, BarrageCrate> barrageByBody = new java.util.HashMap<RigidBody, BarrageCrate>();
ArrayList<BarrageSpark>  barrageSparks   = new ArrayList<BarrageSpark>();
ArrayList<RigidBody>     barrageBodies   = new ArrayList<RigidBody>();
ForceRegistry            barrageRegistry = new ForceRegistry();
SwitchableGravity        barrageGravity  = new SwitchableGravity(new Vector3D(0, BARRAGE_GRAVITY, 0));
BroadPhase               barrageBroad    = new BroadPhase();
CollisionDetector        barrageDetector = new CollisionDetector();
ImpulseResolver          barrageResolver = new ImpulseResolver();
CollisionData            barrageData     = new CollisionData();

int     barrageScore, barrageLives, barrageWave, barrageCombo, barrageBestCombo;
int     barrageIntercepts, barrageBreaches, barrageShots;
int     barrageWaveToSpawn;          // enemies still to launch in this wave
float   barrageSpawnTimer, barrageWavePause, barrageShotTimer;
float   barrageAccum, barrageSlowmo, barrageFlash;
long    barrageLastNs;
boolean barragePaused, barrageOver;
boolean barrageShowTree    = true;
boolean barrageShowSpheres = false;
boolean barrageShowHulls   = false;
boolean barrageAutoSlowmo  = true;
boolean barrageShowAim     = true;
String  barrageBanner      = "";
float   barrageBannerTime  = 0.0f;

float barrageCamX, barrageCamY, barrageCamZ, barrageYaw, barragePitch;

// ==========================================
// Geometry
// ==========================================
float barrageCX()    { return width * 0.5f; }
float barrageHW()    { return getArenaHalfWidth(); }
float barrageHD()    { return getArenaHalfDepth(); }
float barrageGround(){ return getGroundY(); }
float barrageZoneZ() { return barrageHD() * (1.0f - 2.0f * BARRAGE_ZONE_FRACTION); } // z > zoneZ = base

// ==========================================
// Init
// ==========================================
void initBarrage() {
    barrageCrates.clear();
    barrageByBody.clear();
    barrageSparks.clear();
    barrageBodies.clear();
    barrageRegistry.clear();
    barrageData = new CollisionData();
    barrageBroad = new BroadPhase();
    barrageGravity.enabled = true;

    float cx = barrageCX(), hw = barrageHW(), hd = barrageHD();
    float gnd = barrageGround(), ceil = getCeilingY();

    barrageBroad.setWorldBounds(new Point3D(cx - hw, ceil, -hd), new Point3D(cx + hw, gnd, hd));
    // Floor + side walls + back wall (normals point inside). The front stays open: it is the player side.
    barrageBroad.addPlane(new Vector3D(0, -1, 0), new Point3D(cx, gnd, 0),      "floor");
    barrageBroad.addPlane(new Vector3D(1,  0, 0), new Point3D(cx - hw, 0, 0),   "left wall");
    barrageBroad.addPlane(new Vector3D(-1, 0, 0), new Point3D(cx + hw, 0, 0),   "right wall");
    barrageBroad.addPlane(new Vector3D(0,  0, 1), new Point3D(0, 0, -hd),       "back wall");

    barrageScore = 0; barrageLives = BARRAGE_LIVES; barrageWave = 0;
    barrageCombo = 0; barrageBestCombo = 0;
    barrageIntercepts = 0; barrageBreaches = 0; barrageShots = 0;
    barrageAccum = 0; barrageSlowmo = 0; barrageFlash = 0; barrageShotTimer = 0;
    barragePaused = false; barrageOver = false;
    keyW = false; keyA = false; keyS = false; keyD = false; keySpace = false; keyShift = false;

    barrageSetupCamera();
    barrageStartWave();
    barrageBroad.update();
    barrageLastNs = System.nanoTime();
}

void barrageSetupCamera() {
    barrageCamX  = barrageCX();
    barrageCamY  = barrageGround() - 260.0f;
    barrageCamZ  = barrageHD() + 380.0f;
    barrageYaw   = 0.0f;
    barragePitch = 0.12f;
}

void barrageStartWave() {
    barrageWave++;
    barrageWaveToSpawn = 4 + 2 * barrageWave;
    barrageSpawnTimer  = 1.0f;
    barrageWavePause   = 0.0f;
    barrageShowBanner("Vague " + barrageWave);
}

void barrageShowBanner(String s) {
    barrageBanner = s;
    barrageBannerTime = 1.8f;
}

// Difficulty curve
float barrageSpawnInterval() { return max(0.45f, 1.7f - 0.15f * barrageWave); }
float barrageFlightTime()    { return max(2.6f, 4.6f - 0.22f * barrageWave); }

// ==========================================
// Crates
// ==========================================
BarrageCrate addBarrageCrate(SquareBody body, boolean enemy) {
    body.setLinearDamping(1.0f);
    body.setAngularDamping(0.97f);
    BarrageCrate c = new BarrageCrate(body, enemy);
    barrageCrates.add(c);
    barrageByBody.put(body, c);
    barrageBodies.add(body);
    barrageRegistry.add(body, barrageGravity);
    barrageBroad.addBody(body);
    return c;
}

void removeBarrageCrate(BarrageCrate c) {
    barrageCrates.remove(c);
    barrageByBody.remove(c.body);
    barrageBodies.remove(c.body);
    barrageRegistry.removeBody(c.body);
    barrageBroad.removeBody(c.body);
}

// Enemy: ballistic shot from the back launcher to a random point of the base zone.
// Solving p(T) = p0 + v0 T + 1/2 g T^2 for v0 gives v0 = (target - p0) / T - 1/2 g T.
void spawnBarrageEnemy() {
    float cx = barrageCX(), hw = barrageHW(), hd = barrageHD(), gnd = barrageGround();
    Point3D start  = new Point3D(cx + random(-0.6f, 0.6f) * hw, gnd - random(140, 220), -hd + 70.0f);
    Point3D target = new Point3D(cx + random(-0.8f, 0.8f) * hw, gnd,
                                 random(barrageZoneZ() + 40.0f, hd - 40.0f));
    float T = barrageFlightTime() * random(0.9f, 1.1f);
    Vector3D g  = new Vector3D(0, BARRAGE_GRAVITY, 0);
    Vector3D v0 = target.sub(start).div(T).sub(g.mult(0.5f * T));

    float size = random(36, 50);
    SquareBody body = new SquareBody(start, new Quaternion(arenaRandomUnitVector(), random(TWO_PI)),
                                     BARRAGE_ENEMY_MASS, size);
    body.setVelocity(v0);
    body.setAngularVelocity(arenaRandomUnitVector().mult(random(0.3f, 1.2f)));
    addBarrageCrate(body, true).target = target;
}

Vector3D barrageForward() {
    float cosP = cos(barragePitch);
    return new Vector3D(sin(barrageYaw) * cosP, sin(barragePitch), -cos(barrageYaw) * cosP).normalized();
}

// Direction of the ray from the camera through the mouse (same math as launchArenaBody)
Vector3D barrageAimDirection(float mx, float my) {
    Vector3D forward = barrageForward();
    Vector3D right   = forward.cross(new Vector3D(0, 1, 0)).normalized();
    Vector3D camUp   = right.cross(forward).normalized();
    float halfH = tan(PI / 6.0f);
    float halfW = halfH * (float) width / (float) height;
    float ndcX  = (2.0f * mx / width)  - 1.0f;
    float ndcY  = (2.0f * my / height) - 1.0f;
    return forward.add(right.mult(ndcX * halfW)).add(camUp.mult(ndcY * halfH)).normalized();
}

Point3D barrageMuzzle(Vector3D dir) {
    return new Point3D(barrageCamX, barrageCamY + 60.0f, barrageCamZ).add(dir.mult(90.0f));
}

void fireBarrageShot() {
    if (barrageShotTimer > 0.0f || barrageOver) return;
    Vector3D dir = barrageAimDirection(mouseX, mouseY);
    SquareBody body = new SquareBody(barrageMuzzle(dir), new Quaternion(new Vector3D(0, 1, 0), 0.0f),
                                     BARRAGE_PLAYER_MASS, BARRAGE_PLAYER_SIZE);
    body.setVelocity(dir.mult(BARRAGE_SHOT_SPEED));
    body.setAngularVelocity(new Vector3D(random(-2, 2), random(-2, 2), random(-2, 2)));
    addBarrageCrate(body, false);
    barrageShotTimer = BARRAGE_SHOT_COOLDOWN;
    barrageShots++;
    barrageBroad.update();
}

void barrageBurst(Point3D p, int c, int n) {
    for (int i = 0; i < n; i++) barrageSparks.add(new BarrageSpark(p.getX(), p.getY(), p.getZ(), c));
}

// ==========================================
// Physics step + game rules
// ==========================================
void barragePhysicsStep(float dt) {
    integrateStep(barrageBodies, barrageRegistry, dt, IntegrationMode.VelocityVerlet);
    barrageBroad.update();
    barrageData = barrageDetector.narrowPhase(barrageBroad);
    barrageResolver.resolveContacts(barrageData);
    barrageReadContacts();

    for (int i = barrageCrates.size() - 1; i >= 0; i--) {
        BarrageCrate c = barrageCrates.get(i);
        c.age += dt;
        Point3D p = c.body.getPosition();
        boolean escaped = p.getZ() > barrageHD() + 900.0f || abs(p.getX() - barrageCX()) > barrageHW() + 400.0f
                       || p.getY() > barrageGround() + 300.0f;
        if (c.floorHits >= BARRAGE_MAX_FLOOR_HITS || c.age > BARRAGE_MAX_AGE || escaped) {
            if (c.floorHits >= BARRAGE_MAX_FLOOR_HITS) barrageBurst(p, c.enemy ? color(255, 120, 60) : color(90, 200, 255), 10);
            removeBarrageCrate(c);
        }
    }
}

// Game events come straight from the Contact list of the narrow phase
void barrageReadContacts() {
    java.util.HashSet<BarrageCrate> onFloor = new java.util.HashSet<BarrageCrate>();

    for (Contact ct : barrageData.contacts) {
        BarrageCrate a = barrageByBody.get(ct.bodyA);
        if (a == null) continue;

        if (ct.bodyB == null) {
            // Plane contact; the floor is the only plane whose normal points up (y is down)
            if (ct.normal.getY() < -0.7f) onFloor.add(a);
            continue;
        }

        BarrageCrate b = barrageByBody.get(ct.bodyB);
        if (b == null || a.enemy == b.enemy) continue;
        BarrageCrate enemy = a.enemy ? a : b;
        if (enemy.intercepted || enemy.landed) continue;

        enemy.intercepted = true;
        barrageIntercepts++;
        barrageCombo++;
        barrageBestCombo = max(barrageBestCombo, barrageCombo);
        float height01 = constrain((barrageGround() - ct.point.getY()) / 500.0f, 0, 1);
        int gain = round((100 + 100 * height01) * min(barrageCombo, 5));   // high interceptions are worth more
        barrageScore += gain;
        barrageBurst(ct.point, color(255, 230, 80), 26);
        barrageShowBanner("+" + gain + (barrageCombo > 1 ? "   combo x" + min(barrageCombo, 5) : ""));
        if (barrageAutoSlowmo) barrageSlowmo = BARRAGE_SLOWMO_DURATION;
    }

    for (BarrageCrate c : barrageCrates) {
        boolean now = onFloor.contains(c);
        if (now && !c.touchingFloor) {                    // new touch, not a resting contact
            c.floorHits++;
            if (!c.landed) {
                c.landed = true;
                if (c.enemy && !c.intercepted && !barrageOver && c.body.getPosition().getZ() > barrageZoneZ()) {
                    barrageLives--;
                    barrageBreaches++;
                    barrageCombo = 0;
                    barrageFlash = 0.5f;
                    barrageBurst(c.body.getPosition(), color(255, 60, 40), 40);
                    barrageShowBanner("Brèche !  " + barrageLives + " vie" + (barrageLives > 1 ? "s" : ""));
                    if (barrageLives <= 0) barrageOver = true;
                }
            }
        }
        c.touchingFloor = now;
    }
}

int barragePendingEnemies() {
    int n = 0;
    for (BarrageCrate c : barrageCrates) if (c.enemy && !c.intercepted && !c.landed) n++;
    return n;
}

void barrageUpdateWaves(float dt) {
    if (barrageOver) return;
    if (barrageWaveToSpawn > 0) {
        barrageSpawnTimer -= dt;
        if (barrageSpawnTimer <= 0.0f) {
            spawnBarrageEnemy();
            barrageWaveToSpawn--;
            barrageSpawnTimer = barrageSpawnInterval() * random(0.7f, 1.3f);
        }
    } else if (barragePendingEnemies() == 0) {
        barrageWavePause += dt;
        if (barrageWavePause > 2.0f) barrageStartWave();
    }
}

// ==========================================
// Every frame
// ==========================================
void drawBarrage() {
    long  now   = System.nanoTime();
    float real  = min((now - barrageLastNs) / 1.0e9f, PhysicsConstants.MAX_FRAME_TIME);
    barrageLastNs = now;

    float scale = (barrageSlowmo > 0.0f) ? BARRAGE_SLOWMO_SCALE : 1.0f;
    barrageSlowmo     = max(0.0f, barrageSlowmo - real);
    barrageFlash      = max(0.0f, barrageFlash - real);
    barrageBannerTime = max(0.0f, barrageBannerTime - real);
    barrageShotTimer  = max(0.0f, barrageShotTimer - real);

    if (!barragePaused) {
        float dt = real * scale;
        barrageUpdateWaves(dt);
        barrageAccum += dt;
        while (barrageAccum >= PhysicsConstants.FIXED_TIMESTEP) {
            barragePhysicsStep(PhysicsConstants.FIXED_TIMESTEP);
            barrageAccum -= PhysicsConstants.FIXED_TIMESTEP;
        }
        for (int i = barrageSparks.size() - 1; i >= 0; i--) {
            BarrageSpark s = barrageSparks.get(i);
            s.update(dt);
            if (s.life <= 0) barrageSparks.remove(i);
        }
    }

    if (keyA) barrageYaw -= 1.2f * real;
    if (keyD) barrageYaw += 1.2f * real;
    barrageYaw = constrain(barrageYaw, -0.6f, 0.6f);

    // ---- 3D ----
    background(12, 16, 28);
    Vector3D f = barrageForward();
    perspective(PI / 3.0f, (float) width / height, 5.0f, 20000.0f);
    camera(barrageCamX, barrageCamY, barrageCamZ,
           barrageCamX + f.getX() * 500.0f, barrageCamY + f.getY() * 500.0f, barrageCamZ + f.getZ() * 500.0f,
           0, 1, 0);

    drawBarrageArena();
    lights();
    for (BarrageCrate c : barrageCrates) drawBarrageCrate(c);
    noLights();
    drawBarrageTargets();
    if (barrageShowAim && !barrageOver) drawBarrageAim();
    drawBarrageSparks();

    if (barrageShowTree || barrageShowSpheres) barrageBroad.drawDebug(barrageShowTree, barrageShowSpheres);
    if (barrageShowHulls) drawBarrageContacts();

    drawBarrageHUD();
}

// ==========================================
// Rendering
// ==========================================
void drawBarrageArena() {
    float cx = barrageCX(), hw = barrageHW(), hd = barrageHD(), gnd = barrageGround();
    float minX = cx - hw, maxX = cx + hw, zz = barrageZoneZ();

    // Floor
    noStroke();
    fill(25, 32, 48);
    beginShape(QUADS);
    vertex(minX, gnd + 0.5f, -hd); vertex(maxX, gnd + 0.5f, -hd);
    vertex(maxX, gnd + 0.5f, zz);  vertex(minX, gnd + 0.5f, zz);
    endShape();
    // Base zone (to protect)
    fill(70 + 120 * barrageFlash / 0.5f, 30, 40, 200);
    beginShape(QUADS);
    vertex(minX, gnd + 0.5f, zz); vertex(maxX, gnd + 0.5f, zz);
    vertex(maxX, gnd + 0.5f, hd); vertex(minX, gnd + 0.5f, hd);
    endShape();

    stroke(0, 220, 160, 60);
    strokeWeight(1);
    for (int i = 0; i <= 10; i++) {
        float x = lerp(minX, maxX, i / 10.0f), z = lerp(-hd, hd, i / 10.0f);
        line(x, gnd, -hd, x, gnd, hd);
        line(minX, gnd, z, maxX, gnd, z);
    }
    stroke(255, 80, 80, 220);
    strokeWeight(3);
    line(minX, gnd - 1, zz, maxX, gnd - 1, zz);

    // Walls: outlines only so the tree stays readable
    float top = gnd - 600.0f;
    stroke(0, 255, 200, 140);
    strokeWeight(2);
    noFill();
    line(minX, gnd, -hd, minX, top, -hd); line(maxX, gnd, -hd, maxX, top, -hd);
    line(minX, top, -hd, maxX, top, -hd);
    line(minX, gnd, -hd, minX, gnd, hd);  line(maxX, gnd, -hd, maxX, gnd, hd);
    line(minX, top, -hd, minX, top, hd);  line(maxX, top, -hd, maxX, top, hd);

    // Enemy launcher
    pushMatrix();
    translate(cx, gnd - 70, -hd + 40);
    fill(90, 40, 40);
    stroke(255, 110, 80);
    box(1.3f * hw, 140, 40);
    popMatrix();
}

void drawBarrageCrate(BarrageCrate c) {
    SquareBody b = c.body;
    pushMatrix();
    applyMatrix(b.getRotationMatrix().toPMatrix3D());
    translate(b.geometricCenter.getX(), b.geometricCenter.getY(), b.geometricCenter.getZ());
    if (!c.enemy)            { fill(60, 170, 255);  stroke(200, 240, 255); }
    else if (c.intercepted)  { fill(120, 110, 100); stroke(255, 230, 80); }
    else                     { fill(230, 90, 40);   stroke(255, 210, 160); }
    strokeWeight(1.5f);
    box(b.width, b.height, b.depth);
    // crate planks
    stroke(0, 0, 0, 90);
    line(-b.width * 0.5f, -b.height * 0.5f, b.depth * 0.501f, b.width * 0.5f, b.height * 0.5f, b.depth * 0.501f);
    line(-b.width * 0.5f, b.height * 0.5f, b.depth * 0.501f, b.width * 0.5f, -b.height * 0.5f, b.depth * 0.501f);
    popMatrix();
}

// Landing markers of the enemies still flying
void drawBarrageTargets() {
    float pulse = 0.5f + 0.5f * sin(millis() * 0.012f);
    for (BarrageCrate c : barrageCrates) {
        if (!c.enemy || c.intercepted || c.landed || c.target == null) continue;
        pushMatrix();
        translate(c.target.getX(), c.target.getY() - 2, c.target.getZ());
        rotateX(HALF_PI);
        noFill();
        stroke(255, 70, 50, 120 + 120 * pulse);
        strokeWeight(2);
        ellipse(0, 0, 50 + 12 * pulse, 50 + 12 * pulse);
        line(-14, 0, 14, 0); line(0, -14, 0, 14);
        popMatrix();
    }
}

// Predicted trajectory of the next shot (same ballistic equation as the enemies)
void drawBarrageAim() {
    Vector3D dir = barrageAimDirection(mouseX, mouseY);
    Point3D  p0  = barrageMuzzle(dir);
    Vector3D v0  = dir.mult(BARRAGE_SHOT_SPEED);
    strokeWeight(4);
    for (int i = 1; i <= 24; i++) {
        float t = i * 0.05f;
        float x = p0.getX() + v0.getX() * t;
        float y = p0.getY() + v0.getY() * t + 0.5f * BARRAGE_GRAVITY * t * t;
        float z = p0.getZ() + v0.getZ() * t;
        if (y > barrageGround()) break;
        stroke(120, 220, 255, 230 - i * 8);
        point(x, y, z);
    }
}

void drawBarrageSparks() {
    strokeWeight(4);
    beginShape(POINTS);
    for (BarrageSpark s : barrageSparks) {
        stroke(s.c, 255 * s.life / s.maxLife);
        vertex(s.x, s.y, s.z);
    }
    endShape();
}

void drawBarrageContacts() {
    for (BarrageCrate c : barrageCrates) c.body.getCollisionHull().drawWireframe(c.body.getRotationMatrix());
    for (Contact ct : barrageData.contacts) {
        pushMatrix();
        translate(ct.point.getX(), ct.point.getY(), ct.point.getZ());
        noStroke();
        fill(255, 240, 60);
        sphereDetail(6);
        sphere(3.5f);
        popMatrix();
        stroke(255, 80, 80);
        strokeWeight(2);
        line(ct.point.getX(), ct.point.getY(), ct.point.getZ(),
             ct.point.getX() + ct.normal.getX() * 22, ct.point.getY() + ct.normal.getY() * 22,
             ct.point.getZ() + ct.normal.getZ() * 22);
    }
}

void drawBarrageHUD() {
    hint(DISABLE_DEPTH_TEST);
    camera();
    perspective();
    noLights();

    if (barrageFlash > 0) {
        noStroke();
        fill(255, 0, 0, 110 * barrageFlash / 0.5f);
        rect(0, 0, width, height);
    }
    if (barrageSlowmo > 0) {
        noFill();
        stroke(255, 230, 80, 160);
        strokeWeight(8);
        rect(4, 4, width - 8, height - 8);
    }

    noStroke();
    fill(0, 0, 0, 175);
    rect(0, 0, width, 118);

    textAlign(LEFT, TOP);
    fill(255);
    textSize(30);
    text("BARRAGE", 18, 8);
    textSize(22);
    fill(255, 220, 80);
    text("Score " + barrageScore, 190, 14);
    fill(255, 110, 90);
    text("Vies", 400, 14);
    for (int i = 0; i < BARRAGE_LIVES; i++) {
        stroke(255, 110, 90);
        strokeWeight(2);
        if (i < barrageLives) fill(255, 110, 90); else noFill();
        rect(452 + i * 26, 19, 18, 18);
    }
    noStroke();
    fill(140, 220, 255);
    text("Vague " + barrageWave + "   Interceptions " + barrageIntercepts + "   Combo x" + min(barrageCombo, 5), 650, 14);

    textSize(14);
    fill(200, 200, 120);
    int nContacts = (barrageData != null) ? barrageData.contacts.size() : 0;
    String method = (barrageDetector.method == CollisionMethod.SAT) ? "SAT" : "prog. linéaire";
    text(barrageBroad.getStatsString() + " | contacts " + nContacts + " | phase restreinte " + method, 18, 50);
    fill(170);
    text("[Clic gauche] Tirer   [A/D] Tourner   [K] Arbre k-d   [B] Sphères englobantes   [H] Enveloppes + contacts   "
       + "[T] Ralenti auto " + (barrageAutoSlowmo ? "ON" : "OFF") + "   [J] Visée   [L] SAT/LP   [P] Pause   [R] Rejouer   [ESC] Menu", 18, 72);

    float lx = 18, ly = 94;
    lx = drawLegendItem(lx, ly, color(230, 90, 40),  "caisse ennemie");
    lx = drawLegendItem(lx, ly, color(60, 170, 255), "ta caisse");
    lx = drawLegendItem(lx, ly, color(120, 110, 100), "interceptée");
    if (barrageShowTree) {
        lx = drawLegendItem(lx, ly, color(255, 70, 70), "coupe x");
        lx = drawLegendItem(lx, ly, color(70, 255, 70), "coupe y");
        lx = drawLegendItem(lx, ly, color(70, 70, 255), "coupe z");
    }

    // Crosshair
    stroke(120, 220, 255, barrageShotTimer > 0 ? 90 : 230);
    strokeWeight(2);
    noFill();
    ellipse(mouseX, mouseY, 26, 26);
    line(mouseX - 18, mouseY, mouseX - 8, mouseY); line(mouseX + 8, mouseY, mouseX + 18, mouseY);
    line(mouseX, mouseY - 18, mouseX, mouseY - 8); line(mouseX, mouseY + 8, mouseX, mouseY + 18);

    if (barrageBannerTime > 0 && !barrageOver) {
        textAlign(CENTER, CENTER);
        textSize(44);
        fill(255, 255, 255, 255 * min(1.0f, barrageBannerTime));
        text(barrageBanner, width * 0.5f, height * 0.28f);
    }
    if (barragePaused && !barrageOver) {
        textAlign(CENTER, CENTER);
        textSize(40);
        fill(255);
        text("PAUSE", width * 0.5f, height * 0.5f);
    }
    if (barrageOver) {
        noStroke();
        fill(0, 0, 0, 190);
        rect(0, 0, width, height);
        textAlign(CENTER, CENTER);
        fill(255, 90, 70);
        textSize(60);
        text("Base détruite", width * 0.5f, height * 0.3f);
        fill(255);
        textSize(26);
        float acc = (barrageShots > 0) ? 100.0f * barrageIntercepts / barrageShots : 0;
        text("Score : " + barrageScore + "     Vague atteinte : " + barrageWave, width * 0.5f, height * 0.42f);
        text("Interceptions : " + barrageIntercepts + "     Meilleur combo : x" + barrageBestCombo
           + "     Précision : " + nf(acc, 1, 0) + " %", width * 0.5f, height * 0.48f);
        fill(180);
        textSize(20);
        text("[R] Rejouer     [ESC] Menu principal", width * 0.5f, height * 0.58f);
    }

    btnBarrageBack.setBounds(width - 190, 14, 175, 44);
    btnBarrageBack.draw();
    hint(ENABLE_DEPTH_TEST);
}

// ==========================================
// Input
// ==========================================
void handleBarrageClick() {
    if (btnBarrageBack.isOver()) { goToMainMenu(); return; }
    if (mouseButton == LEFT && !barragePaused) fireBarrageShot();
}

void handleBarrageMouseDragged() {
    if (mouseButton == RIGHT) {
        barrageYaw   += (mouseX - pmouseX) * 0.004f;
        barragePitch += (mouseY - pmouseY) * 0.004f;
        barrageYaw    = constrain(barrageYaw, -0.6f, 0.6f);
        barragePitch  = constrain(barragePitch, -0.5f, 0.5f);
    }
}

void handleBarrageKey() {
    char k = Character.toLowerCase(key);
    if (k == 'a') keyA = true;
    if (k == 'd') keyD = true;
    if (k == 'k') barrageShowTree    = !barrageShowTree;
    if (k == 'b') barrageShowSpheres = !barrageShowSpheres;
    if (k == 'h') barrageShowHulls   = !barrageShowHulls;
    if (k == 't') barrageAutoSlowmo  = !barrageAutoSlowmo;
    if (k == 'j') barrageShowAim     = !barrageShowAim;
    if (k == 'p') barragePaused      = !barragePaused;
    if (k == 'v') barrageSetupCamera();
    if (k == 'r') initBarrage();
    if (k == 'l') {
        barrageDetector.method = (barrageDetector.method == CollisionMethod.SAT)
            ? CollisionMethod.LINEAR_PROGRAMMING : CollisionMethod.SAT;
    }
}

void handleBarrageKeyReleased() {
    char k = Character.toLowerCase(key);
    if (k == 'a') keyA = false;
    if (k == 'd') keyD = false;
}
