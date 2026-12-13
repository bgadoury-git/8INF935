// ==========================================
// Collision resolution with impulses (chapter 6, extended to rigid bodies)
// ------------------------------------------
// Input : the CollisionData produced by the narrow phase (CollisionDetector).
// Output: new linear AND angular velocities for every body in contact,
//         and bodies pushed out of interpenetration.
//
// Contact convention (set by CollisionDetector):
//   n      unit normal, points from B toward A (it pushes A out of B)
//   point  world contact point
//   bodyB  null for a wall (infinite mass, never moves)
//
// 1) Velocity: the impulse J = j n is applied at the contact point
//      A receives +J, B receives -J  (Newton's 3rd law)
//      delta_v = J / m          delta_L = r x J      (r = point - center of mass)
//
//    Phase 2 (particles):   j = -(1 + e) v_rel.n / (1/mA + 1/mB)
//    Rigid bodies (phase 4): the contact point also moves because of rotation,
//      v_point = v + omega x r
//    and part of the impulse becomes spin instead of translation, so the
//    denominator gains one angular term per body:
//      j = -(1 + e) v_rel.n / ( 1/mA + 1/mB + n.[(IA^-1 (rA x n)) x rA] + n.[(IB^-1 (rB x n)) x rB] )
//
// 2) Several contacts at once (a box lying on the floor touches it with 4 corners):
//    sequential impulses. Each contact is solved in turn, several passes, and the
//    TOTAL impulse of each contact is kept >= 0 (a contact can push, never pull).
//    This lets a later pass take back part of an impulse that was too strong,
//    so the 4 corners end up sharing the load evenly.
//
// 3) Friction (Coulomb): a tangential impulse that opposes sliding, limited by
//      |J_t| <= mu * j_n
//
// 4) Position: impulses only fix velocities; the narrow phase still reports an
//    interpenetration depth. The bodies are moved apart along n, in proportion
//    to their inverse masses (as in phase 2).
// ==========================================

class ImpulseResolver {
    // ---------- parameters ----------
    int   velocityIterations = 10;     // passes of the sequential impulse solver
    float restingSpeedLimit  = 4.0f;   // below this approach speed (px/s) no bounce: e = 0 (about 1.3 g dt, stops jitter on the floor)
    float penetrationSlop    = 0.01f;  // allowed penetration (px), avoids fighting over tiny overlaps
    float positionPercent    = 0.85f;  // share of the penetration fixed in one step (100% overshoots)

    // ---------- stats of the last call (HUD, oral demo, tests) ----------
    int   lastContactCount   = 0;      // contacts received
    int   lastActiveContacts = 0;      // contacts that actually received a normal impulse
    float lastMaxImpulse     = 0.0f;   // largest normal impulse j_n
    float lastTotalImpulse   = 0.0f;   // sum of the normal impulses
    float[] lastNormalImpulse = new float[0];   // j_n of each contact, same order as data.contacts

    // Resolve every contact of one physics step
    void resolveContacts(CollisionData data) {
        lastContactCount   = 0;
        lastActiveContacts = 0;
        lastMaxImpulse     = 0.0f;
        lastTotalImpulse   = 0.0f;
        if (data == null || data.contacts.isEmpty()) {
            lastNormalImpulse = new float[0];
            return;
        }

        ArrayList<ContactSolverPoint> points = prepare(data.contacts);
        solveVelocities(points);
        resolvePositions(data.contacts);
        collectStats(points);
    }

    // ==========================================
    // Step 0: everything that stays constant during the passes
    // (lever arms, inverse inertia tensors, effective masses, target velocity)
    // ==========================================
    private ArrayList<ContactSolverPoint> prepare(ArrayList<Contact> contacts) {
        ArrayList<ContactSolverPoint> points = new ArrayList<ContactSolverPoint>(contacts.size());
        for (Contact c : contacts) {
            ContactSolverPoint p = new ContactSolverPoint(c);
            RigidBody a = c.bodyA;
            RigidBody b = c.bodyB;
            if (a == null) { points.add(p); continue; }

            p.invMassA = a.getInverseMass();
            p.invMassB = (b != null) ? b.getInverseMass() : 0.0f;   // wall = infinite mass
            p.valid    = (p.invMassA + p.invMassB) > 0.0f;
            if (!p.valid) { points.add(p); continue; }

            // Lever arms r = contact point - center of mass
            p.rA = c.point.sub(a.getPosition());
            p.rB = (b != null) ? c.point.sub(b.getPosition()) : new Vector3D();
            if (p.invMassA > 0.0f) p.invIA = a.getInverseInertiaTensorWorld();
            if (p.invMassB > 0.0f) p.invIB = b.getInverseInertiaTensorWorld();

            // Two tangent directions perpendicular to n, for friction
            p.t1 = anyPerpendicular(c.normal);
            p.t2 = c.normal.cross(p.t1);

            // Effective mass along each direction: 1 / denominator of the j formula
            p.massN  = inverseOrZero(effectiveMassDenom(p, c.normal));
            p.massT1 = inverseOrZero(effectiveMassDenom(p, p.t1));
            p.massT2 = inverseOrZero(effectiveMassDenom(p, p.t2));

            // Restitution: the separating speed we want after the impact is -e * (approach speed),
            // decided ONCE from the velocity before any impulse.
            float vn = relativeVelocity(p).dot(c.normal);
            float e  = (-vn > restingSpeedLimit) ? c.restitution : 0.0f;   // resting contact: no bounce
            p.targetVn = (vn < 0.0f) ? -e * vn : 0.0f;

            points.add(p);
        }
        return points;
    }

    // ==========================================
    // Steps 1-3: sequential impulses (normal + friction)
    // ==========================================
    private void solveVelocities(ArrayList<ContactSolverPoint> points) {
        for (int iter = 0; iter < velocityIterations; iter++) {
            float largestChange = 0.0f;

            for (ContactSolverPoint p : points) {
                if (!p.valid || p.massN <= 0.0f) continue;
                Vector3D n = p.contact.normal;

                // --- Normal impulse ---
                // Missing speed along n, times the effective mass = impulse needed
                float vn = relativeVelocity(p).dot(n);
                float dj = (p.targetVn - vn) * p.massN;

                // Clamp the TOTAL impulse of this contact to >= 0 (push only)
                float oldJn = p.jn;
                p.jn = Math.max(oldJn + dj, 0.0f);
                dj   = p.jn - oldJn;
                if (dj != 0.0f) applyImpulse(p, n.mult(dj));
                largestChange = Math.max(largestChange, Math.abs(dj));

                // --- Friction impulse (Coulomb cone |Jt| <= mu jn) ---
                float mu = p.contact.friction;
                if (mu <= 0.0f) continue;

                Vector3D vRel = relativeVelocity(p);
                float djt1 = -vRel.dot(p.t1) * p.massT1;   // impulse that would stop sliding along t1
                float djt2 = -vRel.dot(p.t2) * p.massT2;   // ... and along t2

                float newJt1 = p.jt1 + djt1;
                float newJt2 = p.jt2 + djt2;
                float maxFriction = mu * p.jn;
                float len = (float) Math.sqrt(newJt1 * newJt1 + newJt2 * newJt2);
                if (len > maxFriction && len > 0.0f) {            // outside the cone: kinetic friction
                    float s = maxFriction / len;
                    newJt1 *= s;
                    newJt2 *= s;
                }
                djt1 = newJt1 - p.jt1;
                djt2 = newJt2 - p.jt2;
                p.jt1 = newJt1;
                p.jt2 = newJt2;
                if (djt1 != 0.0f || djt2 != 0.0f) {
                    applyImpulse(p, p.t1.mult(djt1).add(p.t2.mult(djt2)));
                }
            }

            if (largestChange < 1e-4f) break;   // converged: no contact needs more
        }
    }

    // ==========================================
    // Step 4: positional correction (removes interpenetration)
    // ------------------------------------------
    // A body touching with several corners must not be pushed once per corner:
    // we remember how far each body already moved along n and only fix what is left.
    // ==========================================
    private void resolvePositions(ArrayList<Contact> contacts) {
        java.util.HashMap<RigidBody, Vector3D> shifts = new java.util.HashMap<RigidBody, Vector3D>();

        for (Contact c : contacts) {
            RigidBody a = c.bodyA;
            RigidBody b = c.bodyB;
            if (a == null) continue;

            float invMassA = a.getInverseMass();
            float invMassB = (b != null) ? b.getInverseMass() : 0.0f;
            float totalInvMass = invMassA + invMassB;
            if (totalInvMass <= 0.0f) continue;

            // How much of this penetration was already removed by earlier contacts
            Vector3D shiftA = shifts.get(a);
            Vector3D shiftB = (b != null) ? shifts.get(b) : null;
            float alreadyMoved = 0.0f;
            if (shiftA != null) alreadyMoved += shiftA.dot(c.normal);
            if (shiftB != null) alreadyMoved -= shiftB.dot(c.normal);

            float remaining = c.penetration - alreadyMoved - penetrationSlop;
            if (remaining <= 0.0f) continue;

            // Lighter body moves more: share = (1/m) / (1/mA + 1/mB)
            float correction = remaining * positionPercent;
            Vector3D deltaA = c.normal.mult(correction * (invMassA / totalInvMass));
            a.moveSilently(deltaA);
            shifts.put(a, (shiftA == null) ? deltaA : shiftA.add(deltaA));

            if (b != null && invMassB > 0.0f) {
                Vector3D deltaB = c.normal.mult(-correction * (invMassB / totalInvMass));
                b.moveSilently(deltaB);
                shifts.put(b, (shiftB == null) ? deltaB : shiftB.add(deltaB));
            }
        }
    }

    // ==========================================
    // Helpers
    // ==========================================

    // Velocity of the contact point of A relative to the one of B: (vA + wA x rA) - (vB + wB x rB)
    private Vector3D relativeVelocity(ContactSolverPoint p) {
        RigidBody a = p.contact.bodyA;
        RigidBody b = p.contact.bodyB;
        Vector3D velA = a.getVelocity().add(a.getAngularVelocity().cross(p.rA));
        if (b == null) return velA;
        Vector3D velB = b.getVelocity().add(b.getAngularVelocity().cross(p.rB));
        return velA.sub(velB);
    }

    // +J on A, -J on B, both at the contact point (changes v AND L)
    private void applyImpulse(ContactSolverPoint p, Vector3D impulse) {
        p.contact.bodyA.applyImpulseAtPoint(impulse, p.contact.point);
        if (p.contact.bodyB != null) p.contact.bodyB.applyImpulseAtPoint(impulse.negate(), p.contact.point);
    }

    // Speed change of the contact points along d for a unit impulse along d:
    //   1/mA + 1/mB + d.[(IA^-1 (rA x d)) x rA] + d.[(IB^-1 (rB x d)) x rB]
    private float effectiveMassDenom(ContactSolverPoint p, Vector3D d) {
        float denom = p.invMassA + p.invMassB;
        if (p.invMassA > 0.0f) denom += p.invIA.transform(p.rA.cross(d)).cross(p.rA).dot(d);
        if (p.invMassB > 0.0f) denom += p.invIB.transform(p.rB.cross(d)).cross(p.rB).dot(d);
        return denom;
    }

    private float inverseOrZero(float denom) {
        return (denom > 1e-8f) ? 1.0f / denom : 0.0f;
    }

    // A unit vector perpendicular to n (cross n with the world axis it is least aligned with)
    Vector3D anyPerpendicular(Vector3D n) {
        Vector3D axis = (Math.abs(n.getX()) < 0.57f) ? new Vector3D(1, 0, 0) : new Vector3D(0, 1, 0);
        return n.cross(axis).normalized();
    }

    private void collectStats(ArrayList<ContactSolverPoint> points) {
        lastContactCount  = points.size();
        lastNormalImpulse = new float[points.size()];
        for (int i = 0; i < points.size(); i++) {
            float jn = points.get(i).jn;
            lastNormalImpulse[i] = jn;
            if (jn > 0.0f) lastActiveContacts++;
            lastTotalImpulse += jn;
            lastMaxImpulse = Math.max(lastMaxImpulse, jn);
        }
    }

    String getStatsString() {
        return "Impulses | contacts " + lastContactCount
             + " | pushing " + lastActiveContacts
             + " | max j " + nf(lastMaxImpulse, 0, 1)
             + " | total j " + nf(lastTotalImpulse, 0, 1);
    }
}

// ==========================================
// Solver data of one contact (lives only during resolveContacts)
// ==========================================
class ContactSolverPoint {
    Contact  contact;
    boolean  valid = false;

    float    invMassA, invMassB;
    Vector3D rA, rB;                  // lever arms
    Matrix3  invIA, invIB;            // world inverse inertia tensors (null for a wall)
    Vector3D t1, t2;                  // friction directions

    float    massN, massT1, massT2;   // effective masses along n, t1, t2
    float    targetVn;                // wanted separating speed along n: -e * v_approach

    float    jn  = 0.0f;              // accumulated normal impulse (always >= 0)
    float    jt1 = 0.0f, jt2 = 0.0f;  // accumulated friction impulse

    ContactSolverPoint(Contact contact) {
        this.contact = contact;
    }
}
