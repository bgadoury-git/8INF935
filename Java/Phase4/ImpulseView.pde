// ==========================================
// Impulse display for the arena (cyan arrows)
// ------------------------------------------
// One arrow per contact that received an impulse: starts at the contact point,
// follows the normal n, and gets longer when the impulse j is stronger.
//
// - Resting contact: the impulse is the same at every step, the arrow stays.
// - Impact: it lasts a single step (1/60 s), too short to be seen, so the
//   arrow is kept on screen for a moment and fades out.
// ==========================================

final float IMPACT_MIN_IMPULSE = 60.0f;   // above this it is an impact, not a body at rest
final float IMPACT_SHOW_TIME   = 0.8f;    // seconds an impact arrow stays visible
final int   IMPACT_MAX_ARROWS  = 300;     // the oldest arrows are dropped above this

class ImpactArrow {
    Point3D  point;
    Vector3D normal;
    float    impulse;
    float    timeLeft = IMPACT_SHOW_TIME;

    ImpactArrow(Contact c, float impulse) {
        this.point   = c.point;
        this.normal  = c.normal;
        this.impulse = impulse;
    }
}

ArrayList<ImpactArrow> arenaImpacts = new ArrayList<ImpactArrow>();

// After each physics step: age the old arrows, remember the new impacts
void recordArenaImpacts(float dt) {
    for (int i = arenaImpacts.size() - 1; i >= 0; i--) {
        ImpactArrow a = arenaImpacts.get(i);
        a.timeLeft -= dt;
        if (a.timeLeft <= 0.0f) arenaImpacts.remove(i);
    }

    float[] jn = impulseResolver.lastNormalImpulse;   // same order as the contacts
    for (int i = 0; i < jn.length; i++) {
        if (jn[i] < IMPACT_MIN_IMPULSE) continue;
        if (arenaImpacts.size() >= IMPACT_MAX_ARROWS) arenaImpacts.remove(0);
        arenaImpacts.add(new ImpactArrow(lastCollisionData.contacts.get(i), jn[i]));
    }
}

void drawArenaImpulses() {
    hint(DISABLE_DEPTH_TEST);   // the arrows follow the box edges: draw them on top

    for (ImpactArrow a : arenaImpacts) {
        drawImpulseArrow(a.point, a.normal, a.impulse, 255.0f * a.timeLeft / IMPACT_SHOW_TIME);
    }

    float[] jn = impulseResolver.lastNormalImpulse;
    if (lastCollisionData != null && jn.length == lastCollisionData.contacts.size()) {
        for (int i = 0; i < jn.length; i++) {
            if (jn[i] <= 0.01f || jn[i] >= IMPACT_MIN_IMPULSE) continue;   // impacts are drawn above
            Contact c = lastCollisionData.contacts.get(i);
            drawImpulseArrow(c.point, c.normal, jn[i], 255.0f);
        }
    }

    hint(ENABLE_DEPTH_TEST);
}

void drawImpulseArrow(Point3D start, Vector3D n, float impulse, float alpha) {
    // Square root: a resting contact (j ~ 10) and a strong impact (j ~ 1000) both stay readable
    float    len  = min(18.0f + 4.0f * sqrt(impulse), 140.0f);
    Point3D  tip  = start.add(n.mult(len));
    Point3D  neck = start.add(n.mult(len - 8.0f));
    Vector3D side = impulseResolver.anyPerpendicular(n).mult(5.0f);

    stroke(60, 230, 255, alpha);
    strokeWeight(4.0f);
    drawLine3D(start, tip);
    drawLine3D(tip, neck.add(side));
    drawLine3D(tip, neck.sub(side));
}

void drawLine3D(Point3D a, Point3D b) {
    line(a.getX(), a.getY(), a.getZ(), b.getX(), b.getY(), b.getZ());
}
