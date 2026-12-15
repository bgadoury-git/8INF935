// ==========================================
// ContactResolver: Rigid-Body Impulse & Penetration Resolution
// ------------------------------------------
// Resolves CollisionData contacts produced by CollisionDetector:
//   1. Sequential velocity + Coulomb friction impulses via applyImpulseAtPoint()
//   2. Mass-weighted positional penetration resolution (deduplicated across multi-point manifolds)
// ==========================================

class ContactResolver {
    int   velocityIterations = 6;
    float penetrationSlop    = 0.01f;
    float positionPercent    = 0.85f;
    float restingSpeedLimit  = 3.5f;   // clamp restitution at tiny closing speeds (resting stability)

    void resolveContacts(CollisionData data) {
        if (data == null || data.contacts.isEmpty()) return;
        resolveVelocities(data.contacts);
        resolvePositions(data.contacts);
    }

    private void resolveVelocities(ArrayList<Contact> contacts) {
        for (int iter = 0; iter < velocityIterations; iter++) {
            boolean anyApplied = false;

            for (int i = 0; i < contacts.size(); i++) {
                Contact c = contacts.get(i);
                RigidBody a = c.bodyA;
                RigidBody b = c.bodyB;
                if (a == null) continue;

                float invMassA = a.getInverseMass();
                float invMassB = (b != null) ? b.getInverseMass() : 0.0f;
                if (invMassA + invMassB <= 0.0f) continue;

                Vector3D rA = c.point.sub(a.getPosition());
                Vector3D rB = (b != null) ? c.point.sub(b.getPosition()) : new Vector3D();

                Vector3D velA = a.getVelocity().add(a.getAngularVelocity().cross(rA));
                Vector3D velB = (b != null)
                    ? b.getVelocity().add(b.getAngularVelocity().cross(rB))
                    : new Vector3D();
                Vector3D vRel = velA.sub(velB);

                Vector3D n = c.normal;
                float vn = vRel.dot(n);
                if (vn >= 0.0f) continue; // separating at this contact

                Matrix3 invIA = a.getInverseInertiaTensorWorld();
                Matrix3 invIB = (b != null) ? b.getInverseInertiaTensorWorld() : null;

                float denomN = effectiveMassDenom(invMassA, invIA, rA, invMassB, invIB, rB, n);
                if (denomN <= 1e-8f) continue;

                float e = (-vn < restingSpeedLimit) ? 0.0f : c.restitution;
                float jn = -(1.0f + e) * vn / denomN;
                if (jn <= 0.0f) continue;

                Vector3D impulseN = n.mult(jn);
                a.applyImpulseAtPoint(impulseN, c.point);
                if (b != null) b.applyImpulseAtPoint(impulseN.negate(), c.point);
                anyApplied = true;

                // Coulomb friction impulse along tangential relative velocity
                if (c.friction > 0.0f) {
                    velA = a.getVelocity().add(a.getAngularVelocity().cross(rA));
                    velB = (b != null)
                        ? b.getVelocity().add(b.getAngularVelocity().cross(rB))
                        : new Vector3D();
                    vRel = velA.sub(velB);

                    Vector3D vT = vRel.sub(n.mult(vRel.dot(n)));
                    float vtLenSq = vT.lengthSquared();
                    if (vtLenSq > 1e-6f) {
                        Vector3D t = vT.div((float) Math.sqrt(vtLenSq));
                        float denomT = effectiveMassDenom(invMassA, invIA, rA, invMassB, invIB, rB, t);
                        if (denomT > 1e-8f) {
                            float jt = -vRel.dot(t) / denomT;
                            float maxF = c.friction * jn;
                            jt = constrain(jt, -maxF, maxF);
                            Vector3D impulseT = t.mult(jt);
                            a.applyImpulseAtPoint(impulseT, c.point);
                            if (b != null) b.applyImpulseAtPoint(impulseT.negate(), c.point);
                        }
                    }
                }
            }

            if (!anyApplied) break;
        }
    }

    private float effectiveMassDenom(float invMassA, Matrix3 invIA, Vector3D rA,
                                     float invMassB, Matrix3 invIB, Vector3D rB,
                                     Vector3D dir) {
        float denom = invMassA + invMassB;
        if (invMassA > 0.0f) {
            Vector3D rCrossD = rA.cross(dir);
            Vector3D angA    = invIA.transform(rCrossD).cross(rA);
            denom += angA.dot(dir);
        }
        if (invMassB > 0.0f && invIB != null) {
            Vector3D rCrossD = rB.cross(dir);
            Vector3D angB    = invIB.transform(rCrossD).cross(rB);
            denom += angB.dot(dir);
        }
        return denom;
    }

    // Push bodies out of interpenetration while accounting for already-applied shifts
    // so multi-point face manifolds do not over-correct by N×.
    private void resolvePositions(ArrayList<Contact> contacts) {
        java.util.HashMap<RigidBody, Vector3D> shifts = new java.util.HashMap<RigidBody, Vector3D>();

        for (int i = 0; i < contacts.size(); i++) {
            Contact c = contacts.get(i);
            RigidBody a = c.bodyA;
            RigidBody b = c.bodyB;
            if (a == null) continue;

            float invMassA = a.getInverseMass();
            float invMassB = (b != null) ? b.getInverseMass() : 0.0f;
            float totalInvMass = invMassA + invMassB;
            if (totalInvMass <= 0.0f) continue;

            Vector3D shiftA = shifts.get(a);
            Vector3D shiftB = (b != null) ? shifts.get(b) : null;
            float alreadyMoved = 0.0f;
            if (shiftA != null) alreadyMoved += shiftA.dot(c.normal);
            if (shiftB != null) alreadyMoved -= shiftB.dot(c.normal);

            float remPen = c.penetration - alreadyMoved - penetrationSlop;
            if (remPen <= 0.0f) continue;

            float corr = remPen * positionPercent;
            Vector3D deltaA = c.normal.mult(corr * (invMassA / totalInvMass));
            a.moveSilently(deltaA);
            shifts.put(a, (shiftA == null) ? deltaA : shiftA.add(deltaA));

            if (b != null && invMassB > 0.0f) {
                Vector3D deltaB = c.normal.mult(-corr * (invMassB / totalInvMass));
                b.moveSilently(deltaB);
                shifts.put(b, (shiftB == null) ? deltaB : shiftB.add(deltaB));
            }
        }
    }
}
