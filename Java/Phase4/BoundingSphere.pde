// ==========================================
// Bounding sphere V(A) = (p ; r)
// ==========================================
class BoundingSphere {
    Point3D center;   // world-space center
    float   radius;

    BoundingSphere(Point3D center, float radius) {
        this.center = new Point3D(center.getX(), center.getY(), center.getZ());
        this.radius = radius;
    }

    // Center coordinate on one axis (0 = x, 1 = y, 2 = z)
    float coord(int axis) {
        if (axis == 0) return center.getX();
        if (axis == 1) return center.getY();
        return center.getZ();
    }

    // Projection interval [min, max] of the sphere on one axis
    float getMin(int axis) { return coord(axis) - radius; }
    float getMax(int axis) { return coord(axis) + radius; }

    // Spheres overlap
    boolean overlaps(BoundingSphere other) {
        float rSum = radius + other.radius;
        return center.distanceSquaredTo(other.center) <= rSum * rSum;
    }

    // Signed distance from the center to the plane, t = n * (C − P)
    float signedDistanceToPlane(BroadPhasePlane plane) {
        return plane.normal.dot(center.sub(plane.point));
    }

    // Sphere touch or cross the plane
    boolean touchesPlane(BroadPhasePlane plane) {
        return signedDistanceToPlane(plane) <= radius;
    }

    public String toString() {
        return "BoundingSphere(" + center + ", r=" + radius + ")";
    }
}

// ==========================================
// Plane n * (x − P) = 0, normal n points to the "free" side (inside the arena)
// Planes are tested separately and are not in kd-tree
// ==========================================
class BroadPhasePlane {
    Vector3D normal;
    Point3D  point;    // any point on the plane
    Object   tag;

    BroadPhasePlane(Vector3D normal, Point3D point, Object tag) {
        this.normal = normal.normalized();
        this.point  = new Point3D(point.getX(), point.getY(), point.getZ());
        this.tag    = tag;
    }
}

// ==========================================
// spheres overlap: may collide
// ==========================================
class PotentialContact {
    RigidBody bodyA, bodyB;
    Object    primitiveA, primitiveB;   // Box/Primitive given at registration (may be null)

    PotentialContact(RigidBody bodyA, Object primitiveA, RigidBody bodyB, Object primitiveB) {
        this.bodyA = bodyA;  this.primitiveA = primitiveA;
        this.bodyB = bodyB;  this.primitiveB = primitiveB;
    }
}

// ==========================================
// Broad-phase output: a body that may touch a plane
// ==========================================
class PotentialPlaneContact {
    RigidBody       body;
    Object          primitive;   // Box/Primitive
    BroadPhasePlane plane;       // plane.tag is the Plane object

    PotentialPlaneContact(RigidBody body, Object primitive, BroadPhasePlane plane) {
        this.body      = body;
        this.primitive = primitive;
        this.plane     = plane;
    }
}
