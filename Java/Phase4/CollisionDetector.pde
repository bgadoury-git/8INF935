// ==========================================
// Narrow-Phase Collision Detection
// ------------------------------------------
// - Contact & CollisionData structures
// - Hull vs. Plane: closest point / vertex signed distance (PDF pp. 1–2)
// - Hull vs. Hull : asymmetric polyhedron SAT + clipping / edge-edge (PDF p. 4)
//
// Convention:
//   Contact.normal is a unit vector pointing TOWARD bodyA (pushing bodyA out of bodyB / plane).
//   For static planes, bodyB is null and contact.normal == plane.normal.
// ==========================================

class Contact {
    RigidBody bodyA;
    RigidBody bodyB;        // null for infinite-mass static plane
    Point3D   point;        // world-space contact point
    Vector3D  normal;       // unit vector pushing bodyA out (B -> A)
    float     penetration;  // positive overlap depth
    float     restitution;
    float     friction;

    Contact(RigidBody bodyA, RigidBody bodyB, Point3D point, Vector3D normal,
            float penetration, float restitution, float friction) {
        this.bodyA       = bodyA;
        this.bodyB       = bodyB;
        this.point       = point;
        this.normal      = normal;
        this.penetration = penetration;
        this.restitution = restitution;
        this.friction    = friction;
    }
}

class CollisionData {
    ArrayList<Contact> contacts = new ArrayList<Contact>();
    int maxContacts = 512;

    void clear() {
        contacts.clear();
    }

    boolean hasSpace() {
        return contacts.size() < maxContacts;
    }

    void addContact(Contact c) {
        if (hasSpace() && c.penetration > 0.0f) {
            contacts.add(c);
        }
    }
}

class CollisionDetector {
    Material wallMaterial = Material.STEEL;
    CollisionMethod method = CollisionMethod.SAT;

    CollisionDetector() {}

    CollisionDetector(CollisionMethod method) {
        this.method = method;
    }

    CollisionData narrowPhase(BroadPhase bp) {
        CollisionData data = new CollisionData();
        for (PotentialPlaneContact pc : bp.getPlaneContacts()) {
            if (!data.hasSpace()) break;
            if (!pc.body.hasFiniteMass()) continue;
            ConvexHull hull = extractHull(pc.body, pc.primitive);
            hullAndPlane(pc.body, hull, pc.plane, data);
        }
        for (PotentialContact cp : bp.getPotentialContacts()) {
            if (!data.hasSpace()) break;
            if (!cp.bodyA.hasFiniteMass() && !cp.bodyB.hasFiniteMass()) continue;
            ConvexHull hullA = extractHull(cp.bodyA, cp.primitiveA);
            ConvexHull hullB = extractHull(cp.bodyB, cp.primitiveB);
            if (method == CollisionMethod.LINEAR_PROGRAMMING) {
                hullAndHullLinearProgram(cp.bodyA, hullA, cp.bodyB, hullB, data);
            } else {
                hullAndHull(cp.bodyA, hullA, cp.bodyB, hullB, data);
            }
        }
        return data;
    }

    private ConvexHull extractHull(RigidBody body, Object primitive) {
        if (primitive instanceof ConvexHull) return (ConvexHull) primitive;
        return body.getCollisionHull();
    }

    void hullAndHullLinearProgram(RigidBody bodyA, ConvexHull hullA,
                                  RigidBody bodyB, ConvexHull hullB,
                                  CollisionData data) {
        if (hullA == null || hullB == null || hullA.vertices.isEmpty() || hullB.vertices.isEmpty()) return;

        LpCollisionResult result = new ConvexHullLinearProgram().solve(
            hullA, bodyA.getRotationMatrix(), hullB, bodyB.getRotationMatrix());
        if (!result.collides) return;

        MaterialInteraction material = PhysicsMaterials.get(bodyA.getMaterial(), bodyB.getMaterial());
        data.addContact(new Contact(
            bodyA, bodyB, result.point, result.normal, result.penetration,
            material.restitution, material.kineticFriction
        ));
    }

    // ------------------------------------------
    // Hull vs. Plane (PDF pp. 1–2): t = n · (Q − P), R = Q − t n
    // ------------------------------------------
    void hullAndPlane(RigidBody body, ConvexHull hull, BroadPhasePlane plane, CollisionData data) {
        if (hull == null || hull.vertices.isEmpty()) return;

        Matrix4 transform = body.getRotationMatrix();
        MaterialInteraction mat = PhysicsMaterials.get(body.getMaterial(), wallMaterial);

        for (int i = 0; i < hull.vertices.size(); i++) {
            if (!data.hasSpace()) break;
            Point3D qWorld = transform.transform(hull.vertices.get(i));
            float t = plane.normal.dot(qWorld.sub(plane.point));
            if (t < 0.0f) {
                // Impact point R = Q - t * n (projected onto plane)
                Point3D rWorld = qWorld.sub(plane.normal.mult(t));
                data.addContact(new Contact(
                    body, null, rWorld, plane.normal, -t,
                    mat.restitution, mat.kineticFriction
                ));
            }
        }
    }

    // ------------------------------------------
    // Hull vs. Hull: Asymmetric Polyhedron SAT (PDF p. 4)
    // ------------------------------------------
    void hullAndHull(RigidBody bodyA, ConvexHull hullA, RigidBody bodyB, ConvexHull hullB, CollisionData data) {
        if (hullA == null || hullB == null || hullA.vertices.isEmpty() || hullB.vertices.isEmpty()) return;

        Matrix4 tA = bodyA.getRotationMatrix();
        Matrix4 tB = bodyB.getRotationMatrix();

        Point3D  posA = bodyA.getPosition();
        Point3D  posB = bodyB.getPosition();
        Point3D  cA   = tA.transform(hullA.localBoundingCenter);
        Point3D  cB   = tB.transform(hullB.localBoundingCenter);
        Vector3D centerBtoA = cA.sub(cB);

        float[] mmA = new float[2];
        float[] mmB = new float[2];

        float    bestFacePen   = Float.MAX_VALUE;
        int      bestFaceOwner = -1; // 0 = A, 1 = B
        Vector3D bestFaceAxis  = null;

        // 1. Face normals of A
        for (int i = 0; i < hullA.uniqueFaceNormals.size(); i++) {
            Vector3D axis = tA.transformDirection(hullA.uniqueFaceNormals.get(i)).normalized();
            float overlap = axisOverlap(hullA, tA, posA, hullB, tB, posB, axis, mmA, mmB);
            if (overlap <= 0.0f) return;
            if (overlap < bestFacePen) {
                bestFacePen   = overlap;
                bestFaceOwner = 0;
                bestFaceAxis  = axis;
            }
        }

        // 2. Face normals of B
        for (int i = 0; i < hullB.uniqueFaceNormals.size(); i++) {
            Vector3D axis = tB.transformDirection(hullB.uniqueFaceNormals.get(i)).normalized();
            float overlap = axisOverlap(hullA, tA, posA, hullB, tB, posB, axis, mmA, mmB);
            if (overlap <= 0.0f) return;
            if (overlap < bestFacePen) {
                bestFacePen   = overlap;
                bestFaceOwner = 1;
                bestFaceAxis  = axis;
            }
        }

        // Transform unique edge directions to world space once
        int eCountA = hullA.uniqueEdgeDirs.size();
        int eCountB = hullB.uniqueEdgeDirs.size();
        Vector3D[] worldEdgesA = new Vector3D[eCountA];
        Vector3D[] worldEdgesB = new Vector3D[eCountB];
        for (int i = 0; i < eCountA; i++) worldEdgesA[i] = tA.transformDirection(hullA.uniqueEdgeDirs.get(i)).normalized();
        for (int j = 0; j < eCountB; j++) worldEdgesB[j] = tB.transformDirection(hullB.uniqueEdgeDirs.get(j)).normalized();

        // 3. Cross products of every edge of A with every edge of B
        float    bestEdgePen  = Float.MAX_VALUE;
        Vector3D bestEdgeAxis = null;
        Vector3D bestEdgeDirA = null;
        Vector3D bestEdgeDirB = null;

        for (int i = 0; i < eCountA; i++) {
            Vector3D eA = worldEdgesA[i];
            for (int j = 0; j < eCountB; j++) {
                Vector3D eB = worldEdgesB[j];
                Vector3D cross = eA.cross(eB);
                float lenSq = cross.lengthSquared();
                if (lenSq < 1e-6f) continue; // parallel edges
                Vector3D axis = cross.div((float) Math.sqrt(lenSq));

                float overlap = axisOverlap(hullA, tA, posA, hullB, tB, posB, axis, mmA, mmB);
                if (overlap <= 0.0f) return;
                if (overlap < bestEdgePen) {
                    bestEdgePen  = overlap;
                    bestEdgeAxis = axis;
                    bestEdgeDirA = eA;
                    bestEdgeDirB = eB;
                }
            }
        }

        if (bestFaceOwner < 0) return;

        MaterialInteraction mat = PhysicsMaterials.get(bodyA.getMaterial(), bodyB.getMaterial());

        // Prefer face axes slightly over edge-edge axes for flat-face stability
        boolean useEdgeAxis = (bestEdgeAxis != null) && (bestEdgePen < bestFacePen * 0.95f - 1e-3f);

        if (useEdgeAxis) {
            Vector3D normalBtoA = orientBtoA(bestEdgeAxis, centerBtoA);
            emitEdgeEdgeContact(bodyA, hullA, tA, bodyB, hullB, tB,
                                bestEdgeDirA, bestEdgeDirB, normalBtoA, bestEdgePen, mat, data);
        } else {
            Vector3D normalBtoA = orientBtoA(bestFaceAxis, centerBtoA);
            emitFaceContact(bodyA, hullA, tA, bodyB, hullB, tB,
                            bestFaceOwner, normalBtoA, bestFacePen, mat, data);
        }
    }

    private float axisOverlap(ConvexHull hullA, Matrix4 tA, Point3D posA,
                              ConvexHull hullB, Matrix4 tB, Point3D posB,
                              Vector3D worldAxis, float[] mmA, float[] mmB) {
        Vector3D localAxisA = tA.transformInverseDirection(worldAxis);
        Vector3D localAxisB = tB.transformInverseDirection(worldAxis);
        hullA.projectLocal(localAxisA, mmA);
        hullB.projectLocal(localAxisB, mmB);

        float offA = posA.getX() * worldAxis.getX() + posA.getY() * worldAxis.getY() + posA.getZ() * worldAxis.getZ();
        float offB = posB.getX() * worldAxis.getX() + posB.getY() * worldAxis.getY() + posB.getZ() * worldAxis.getZ();

        float minA = mmA[0] + offA, maxA = mmA[1] + offA;
        float minB = mmB[0] + offB, maxB = mmB[1] + offB;
        return Math.min(maxA - minB, maxB - minA);
    }

    private Vector3D orientBtoA(Vector3D axis, Vector3D centerBtoA) {
        return (axis.dot(centerBtoA) < 0.0f) ? axis.negate() : axis;
    }

    // ------------------------------------------
    // Face-face / face-vertex / face-edge contact generation via clipping
    // ------------------------------------------
    private void emitFaceContact(RigidBody bodyA, ConvexHull hullA, Matrix4 tA,
                                 RigidBody bodyB, ConvexHull hullB, Matrix4 tB,
                                 int refOwner, Vector3D normalBtoA, float satPen,
                                 MaterialInteraction mat, CollisionData data) {
        boolean refIsA = (refOwner == 0);
        RigidBody  refBody = refIsA ? bodyA : bodyB;
        RigidBody  incBody = refIsA ? bodyB : bodyA;
        ConvexHull refHull = refIsA ? hullA : hullB;
        ConvexHull incHull = refIsA ? hullB : hullA;
        Matrix4    refT    = refIsA ? tA : tB;
        Matrix4    incT    = refIsA ? tB : tA;

        // Outward direction from refBody toward incBody
        Vector3D refOutward = refIsA ? normalBtoA.negate() : normalBtoA;

        int refFaceIdx = refHull.findBestFaceLocal(refT.transformInverseDirection(refOutward));
        int incFaceIdx = incHull.findBestFaceLocal(incT.transformInverseDirection(refOutward.negate()));

        ArrayList<Point3D> refPoly = refHull.getFaceVerticesWorld(refFaceIdx, refT);
        ArrayList<Point3D> incPoly = incHull.getFaceVerticesWorld(incFaceIdx, incT);
        Vector3D refNormal = refT.transformDirection(refHull.faces.get(refFaceIdx).normal).normalized();

        // Compute refPoly centroid to orient side clipping planes outward reliably
        Point3D refCenter = polygonCentroid(refPoly);
        ArrayList<Point3D> clipped = new ArrayList<Point3D>(incPoly);

        int m = refPoly.size();
        for (int i = 0; i < m; i++) {
            Point3D p0 = refPoly.get(i);
            Point3D p1 = refPoly.get((i + 1) % m);
            Vector3D edge = p1.sub(p0);
            Vector3D sideOut = edge.cross(refNormal).normalized();
            if (sideOut.lengthSquared() < 1e-8f) continue;
            if (sideOut.dot(p0.sub(refCenter)) < 0.0f) sideOut = sideOut.negate();

            clipped = clipPolygonHalfSpace(clipped, p0, sideOut);
            if (clipped.isEmpty()) break;
        }

        Point3D refPlanePt = refPoly.get(0);
        ArrayList<Contact> generated = new ArrayList<Contact>();
        for (Point3D q : clipped) {
            float signed = refNormal.dot(q.sub(refPlanePt));
            if (signed < 0.0f) {
                float pen = -signed;
                Point3D contactPt = q.sub(refNormal.mult(0.5f * signed));
                generated.add(new Contact(
                    bodyA, bodyB, contactPt, normalBtoA, pen,
                    mat.restitution, mat.kineticFriction
                ));
            }
        }

        // Fallback if clipping produced nothing (e.g. near-grazing planar case)
        if (generated.isEmpty()) {
            Point3D deepest = null;
            float bestSigned = Float.MAX_VALUE;
            for (Point3D vLocal : incHull.vertices) {
                Point3D vWorld = incT.transform(vLocal);
                float signed = refNormal.dot(vWorld.sub(refPlanePt));
                if (signed < bestSigned) {
                    bestSigned = signed;
                    deepest = vWorld;
                }
            }
            if (deepest != null) {
                data.addContact(new Contact(
                    bodyA, bodyB, deepest, normalBtoA, satPen,
                    mat.restitution, mat.kineticFriction
                ));
            }
            return;
        }

        // Keep up to 4 deepest contacts for manifold stability
        if (generated.size() > 4) {
            java.util.Collections.sort(generated, new java.util.Comparator<Contact>() {
                public int compare(Contact a, Contact b) {
                    return Float.compare(b.penetration, a.penetration);
                }
            });
            for (int i = 0; i < 4; i++) data.addContact(generated.get(i));
        } else {
            for (Contact c : generated) data.addContact(c);
        }
    }

    // Clip polygon to half-space: sideOut · (x - planePt) <= 0
    private ArrayList<Point3D> clipPolygonHalfSpace(ArrayList<Point3D> poly, Point3D planePt, Vector3D sideOut) {
        ArrayList<Point3D> out = new ArrayList<Point3D>();
        int n = poly.size();
        if (n == 0) return out;

        Point3D  prev  = poly.get(n - 1);
        float    dPrev = sideOut.dot(prev.sub(planePt));
        boolean  inPrev = dPrev <= 1e-4f;

        for (int i = 0; i < n; i++) {
            Point3D cur  = poly.get(i);
            float   dCur = sideOut.dot(cur.sub(planePt));
            boolean inCur = dCur <= 1e-4f;

            if (inCur != inPrev) {
                float denom = dPrev - dCur;
                float t = (Math.abs(denom) > 1e-8f) ? (dPrev / denom) : 0.5f;
                t = constrain(t, 0.0f, 1.0f);
                Point3D inter = prev.add(cur.sub(prev).mult(t));
                out.add(inter);
            }
            if (inCur) out.add(cur);

            prev   = cur;
            dPrev  = dCur;
            inPrev = inCur;
        }
        return out;
    }

    private Point3D polygonCentroid(ArrayList<Point3D> poly) {
        float x = 0, y = 0, z = 0;
        for (Point3D p : poly) { x += p.getX(); y += p.getY(); z += p.getZ(); }
        float inv = 1.0f / Math.max(1, poly.size());
        return new Point3D(x * inv, y * inv, z * inv);
    }

    // ------------------------------------------
    // Edge-edge contact generation: closest points between the two supporting edges
    // ------------------------------------------
    private void emitEdgeEdgeContact(RigidBody bodyA, ConvexHull hullA, Matrix4 tA,
                                     RigidBody bodyB, ConvexHull hullB, Matrix4 tB,
                                     Vector3D edgeDirA, Vector3D edgeDirB,
                                     Vector3D normalBtoA, float pen,
                                     MaterialInteraction mat, CollisionData data) {
        Point3D[] segA = findSupportEdgeWorld(hullA, tA, edgeDirA, normalBtoA.negate());
        Point3D[] segB = findSupportEdgeWorld(hullB, tB, edgeDirB, normalBtoA);
        if (segA == null || segB == null) return;

        Point3D contactPt = closestMidpointSegments(segA[0], segA[1], segB[0], segB[1]);
        data.addContact(new Contact(
            bodyA, bodyB, contactPt, normalBtoA, pen,
            mat.restitution, mat.kineticFriction
        ));
    }

    private Point3D[] findSupportEdgeWorld(ConvexHull hull, Matrix4 transform, Vector3D worldEdgeDir, Vector3D towardOther) {
        Vector3D localEdgeDir = transform.transformInverseDirection(worldEdgeDir).normalized();
        Vector3D localToward  = transform.transformInverseDirection(towardOther).normalized();

        HullEdge bestEdge = null;
        float bestProj = -Float.MAX_VALUE;
        for (HullEdge e : hull.edges) {
            if (Math.abs(e.dir.dot(localEdgeDir)) < 0.99f) continue;
            Point3D p0 = hull.vertices.get(e.v0);
            Point3D p1 = hull.vertices.get(e.v1);
            float mx = 0.5f * (p0.getX() + p1.getX());
            float my = 0.5f * (p0.getY() + p1.getY());
            float mz = 0.5f * (p0.getZ() + p1.getZ());
            float proj = mx * localToward.getX() + my * localToward.getY() + mz * localToward.getZ();
            if (proj > bestProj) {
                bestProj = proj;
                bestEdge = e;
            }
        }
        if (bestEdge == null) return null;
        return new Point3D[] {
            transform.transform(hull.vertices.get(bestEdge.v0)),
            transform.transform(hull.vertices.get(bestEdge.v1))
        };
    }

    private Point3D closestMidpointSegments(Point3D p1, Point3D q1, Point3D p2, Point3D q2) {
        Vector3D d1 = q1.sub(p1);
        Vector3D d2 = q2.sub(p2);
        Vector3D r  = p1.sub(p2);
        float a = d1.dot(d1);
        float e = d2.dot(d2);
        float f = d2.dot(r);

        float s, t;
        if (a <= 1e-6f && e <= 1e-6f) {
            return new Point3D(0.5f * (p1.getX() + p2.getX()), 0.5f * (p1.getY() + p2.getY()), 0.5f * (p1.getZ() + p2.getZ()));
        }
        if (a <= 1e-6f) {
            s = 0.0f;
            t = constrain(f / e, 0.0f, 1.0f);
        } else {
            float c = d1.dot(r);
            if (e <= 1e-6f) {
                t = 0.0f;
                s = constrain(-c / a, 0.0f, 1.0f);
            } else {
                float b = d1.dot(d2);
                float denom = a * e - b * b;
                s = (denom != 0.0f) ? constrain((b * f - c * e) / denom, 0.0f, 1.0f) : 0.0f;
                t = (b * s + f) / e;
                if (t < 0.0f) {
                    t = 0.0f;
                    s = constrain(-c / a, 0.0f, 1.0f);
                } else if (t > 1.0f) {
                    t = 1.0f;
                    s = constrain((b - c) / a, 0.0f, 1.0f);
                }
            }
        }
        Point3D c1 = p1.add(d1.mult(s));
        Point3D c2 = p2.add(d2.mult(t));
        return new Point3D(0.5f * (c1.getX() + c2.getX()), 0.5f * (c1.getY() + c2.getY()), 0.5f * (c1.getZ() + c2.getZ()));
    }
}
