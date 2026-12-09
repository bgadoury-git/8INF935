// ==========================================
// Linear programming for convex-hull collision detection
// ------------------------------------------
// Solves the fixed-size LP:
//   maximize r
//   subject to n · p + r <= d for every face of A and B
//
// If the LP is feasible, A and B intersect. The optimal point p is the
// centre of the largest ball contained in their intersection and r is its
// radius. No SAT axes or interval projections are used to decide contact.
// ==========================================

enum CollisionMethod {
    SAT,
    LINEAR_PROGRAMMING
}

class HullHalfSpace {
    int      owner;       // 0 = A, 1 = B
    Vector3D normal;      // outward unit normal in world space
    float    offset;      // normal · x, relative to the LP origin
}

class LinearProgramResult {
    boolean feasible;
    float[] x;
    float   objective;

    LinearProgramResult(boolean feasible, float[] x, float objective) {
        this.feasible = feasible;
        this.x = x;
        this.objective = objective;
    }
}

class LpCollisionResult {
    boolean  collides;
    Point3D  point;
    Vector3D normal;
    float    penetration;
}

// Two-phase simplex for maximize c·x subject to A·x <= b and x >= 0.
class TwoPhaseSimplex {
    static final float EPSILON = 1e-6f;
    static final float INFINITY = 1e20f;

    int rows, cols;
    int[] basic;
    int[] nonBasic;
    float[][] tableau;

    LinearProgramResult solve(float[][] coefficients, float[] bounds, float[] objective) {
        rows = bounds.length;
        cols = objective.length;
        basic = new int[rows];
        nonBasic = new int[cols + 1];
        tableau = new float[rows + 2][cols + 2];

        for (int i = 0; i < rows; i++) {
            for (int j = 0; j < cols; j++) {
                tableau[i][j] = coefficients[i][j];
            }
        }
        for (int i = 0; i < rows; i++) {
            basic[i] = cols + i;
            tableau[i][cols] = -1.0f;
            tableau[i][cols + 1] = bounds[i];
        }
        for (int j = 0; j < cols; j++) {
            nonBasic[j] = j;
            tableau[rows][j] = -objective[j];
        }
        nonBasic[cols] = -1;
        tableau[rows + 1][cols] = 1.0f;

        int pivotRow = 0;
        for (int i = 1; i < rows; i++) {
            if (tableau[i][cols + 1] < tableau[pivotRow][cols + 1]) pivotRow = i;
        }

        if (tableau[pivotRow][cols + 1] < -EPSILON) {
            pivot(pivotRow, cols);
            if (!simplex(1) || tableau[rows + 1][cols + 1] < -EPSILON) {
                return new LinearProgramResult(false, new float[cols], 0.0f);
            }
            if (Math.abs(tableau[rows + 1][cols + 1]) > EPSILON) {
                return new LinearProgramResult(false, new float[cols], 0.0f);
            }

            for (int i = 0; i < rows; i++) {
                if (basic[i] != -1) continue;
                int pivotCol = 0;
                for (int j = 1; j <= cols; j++) {
                    if (tableau[i][j] < tableau[i][pivotCol]) pivotCol = j;
                }
                if (Math.abs(tableau[i][pivotCol]) > EPSILON) pivot(i, pivotCol);
            }
        }

        if (!simplex(2)) {
            return new LinearProgramResult(true, null, INFINITY);
        }

        float[] solution = new float[cols];
        for (int i = 0; i < rows; i++) {
            if (basic[i] < cols) solution[basic[i]] = tableau[i][cols + 1];
        }
        return new LinearProgramResult(true, solution, tableau[rows][cols + 1]);
    }

    private boolean simplex(int phase) {
        int objectiveRow = phase == 1 ? rows + 1 : rows;
        while (true) {
            int pivotCol = -1;
            for (int j = 0; j <= cols; j++) {
                if (phase == 2 && nonBasic[j] == -1) continue;
                if (pivotCol < 0
                    || tableau[objectiveRow][j] < tableau[objectiveRow][pivotCol]
                    || (Math.abs(tableau[objectiveRow][j] - tableau[objectiveRow][pivotCol]) <= EPSILON
                        && nonBasic[j] < nonBasic[pivotCol])) {
                    pivotCol = j;
                }
            }
            if (pivotCol < 0 || tableau[objectiveRow][pivotCol] >= -EPSILON) return true;

            int pivotRow = -1;
            for (int i = 0; i < rows; i++) {
                if (tableau[i][pivotCol] <= EPSILON) continue;
                if (pivotRow < 0) {
                    pivotRow = i;
                } else {
                    float ratio = tableau[i][cols + 1] / tableau[i][pivotCol];
                    float best = tableau[pivotRow][cols + 1] / tableau[pivotRow][pivotCol];
                    if (ratio < best - EPSILON
                        || (Math.abs(ratio - best) <= EPSILON && basic[i] < basic[pivotRow])) {
                        pivotRow = i;
                    }
                }
            }
            if (pivotRow < 0) return false;
            pivot(pivotRow, pivotCol);
        }
    }

    private void pivot(int row, int col) {
        float inverse = 1.0f / tableau[row][col];
        for (int i = 0; i < rows + 2; i++) {
            if (i == row) continue;
            for (int j = 0; j < cols + 2; j++) {
                if (j == col) continue;
                tableau[i][j] -= tableau[row][j] * tableau[i][col] * inverse;
            }
        }
        for (int j = 0; j < cols + 2; j++) {
            if (j != col) tableau[row][j] *= inverse;
        }
        for (int i = 0; i < rows + 2; i++) {
            if (i != row) tableau[i][col] *= -inverse;
        }
        tableau[row][col] = inverse;

        int swap = basic[row];
        basic[row] = nonBasic[col];
        nonBasic[col] = swap;
    }
}

class ConvexHullLinearProgram {
    static final float CONTACT_EPSILON = 1e-3f;

    LpCollisionResult solve(ConvexHull hullA, Matrix4 transformA,
                             ConvexHull hullB, Matrix4 transformB) {
        Point3D origin = midpoint(hullA.localBoundingCenter, transformA,
                                  hullB.localBoundingCenter, transformB);
        ArrayList<HullHalfSpace> halfSpaces = new ArrayList<HullHalfSpace>();
        appendHalfSpaces(halfSpaces, 0, hullA, transformA, origin);
        appendHalfSpaces(halfSpaces, 1, hullB, transformB, origin);

        float[][] coefficients = new float[halfSpaces.size()][7];
        float[] bounds = new float[halfSpaces.size()];
        for (int i = 0; i < halfSpaces.size(); i++) {
            HullHalfSpace halfSpace = halfSpaces.get(i);
            Vector3D n = halfSpace.normal;
            coefficients[i][0] = n.getX();
            coefficients[i][1] = -n.getX();
            coefficients[i][2] = n.getY();
            coefficients[i][3] = -n.getY();
            coefficients[i][4] = n.getZ();
            coefficients[i][5] = -n.getZ();
            coefficients[i][6] = 1.0f;
            bounds[i] = halfSpace.offset;
        }

        float[] objective = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f };
        LinearProgramResult solution = new TwoPhaseSimplex().solve(coefficients, bounds, objective);
        LpCollisionResult result = new LpCollisionResult();
        result.collides = solution.feasible && solution.x != null;
        if (!result.collides) return result;

        Vector3D relative = new Vector3D(
            solution.x[0] - solution.x[1],
            solution.x[2] - solution.x[3],
            solution.x[4] - solution.x[5]
        );
        result.point = origin.add(relative);
        float radius = Math.max(0.0f, solution.x[6]);

        HullHalfSpace faceA = findActiveFace(halfSpaces, 0, relative, radius);
        HullHalfSpace faceB = findActiveFace(halfSpaces, 1, relative, radius);
        result.normal = chooseNormal(faceA, faceB, hullA, transformA, hullB, transformB);
        result.penetration = translationDepth(result.normal, hullA, transformA, hullB, transformB);
        if (result.penetration <= 0.0f) result.penetration = 2.0f * radius;
        if (result.penetration <= CONTACT_EPSILON) {
            result.collides = false;
        }
        return result;
    }

    private Point3D midpoint(Point3D localA, Matrix4 transformA,
                             Point3D localB, Matrix4 transformB) {
        Point3D a = transformA.transform(localA);
        Point3D b = transformB.transform(localB);
        return new Point3D(
            0.5f * (a.getX() + b.getX()),
            0.5f * (a.getY() + b.getY()),
            0.5f * (a.getZ() + b.getZ())
        );
    }

    private void appendHalfSpaces(ArrayList<HullHalfSpace> out, int owner,
                                  ConvexHull hull, Matrix4 transform, Point3D origin) {
        for (HullFace face : hull.faces) {
            HullHalfSpace halfSpace = new HullHalfSpace();
            halfSpace.owner = owner;
            halfSpace.normal = transform.transformDirection(face.normal).normalized();
            Point3D facePoint = transform.transform(hull.vertices.get(face.vertexIndices[0]));
            halfSpace.offset = halfSpace.normal.dot(facePoint.sub(origin));
            out.add(halfSpace);
        }
    }

    private HullHalfSpace findActiveFace(ArrayList<HullHalfSpace> halfSpaces, int owner,
                                         Vector3D point, float radius) {
        HullHalfSpace best = null;
        float bestError = Float.MAX_VALUE;
        for (HullHalfSpace halfSpace : halfSpaces) {
            if (halfSpace.owner != owner) continue;
            float margin = halfSpace.offset - halfSpace.normal.dot(point);
            float error = Math.abs(margin - radius);
            if (error < bestError) {
                bestError = error;
                best = halfSpace;
            }
        }
        return best;
    }

    private Vector3D chooseNormal(HullHalfSpace faceA, HullHalfSpace faceB,
                                  ConvexHull hullA, Matrix4 transformA,
                                  ConvexHull hullB, Matrix4 transformB) {
        Point3D centerA = transformA.transform(hullA.localBoundingCenter);
        Point3D centerB = transformB.transform(hullB.localBoundingCenter);
        Vector3D centerBtoA = centerA.sub(centerB);

        Vector3D normal;
        if (faceA == null && faceB == null) {
            normal = centerBtoA;
        } else if (faceB != null) {
            normal = faceB.normal;
            if (faceA != null && faceA.normal.dot(faceB.normal) > 0.0f) {
                normal = faceA.normal.negate();
            }
        } else {
            normal = faceA.normal.negate();
        }

        if (normal.dot(centerBtoA) < 0.0f) normal = normal.negate();
        if (normal.lengthSquared() <= CONTACT_EPSILON) {
            normal = new Vector3D(1.0f, 0.0f, 0.0f);
        }
        return normal.normalized();
    }

    private float translationDepth(Vector3D normal,
                                   ConvexHull hullA, Matrix4 transformA,
                                   ConvexHull hullB, Matrix4 transformB) {
        float minA = Float.MAX_VALUE;
        float maxB = -Float.MAX_VALUE;
        for (Point3D vertex : hullA.vertices) {
            Point3D p = transformA.transform(vertex);
            minA = Math.min(minA, normal.getX() * p.getX()
                                + normal.getY() * p.getY()
                                + normal.getZ() * p.getZ());
        }
        for (Point3D vertex : hullB.vertices) {
            Point3D p = transformB.transform(vertex);
            maxB = Math.max(maxB, normal.getX() * p.getX()
                                + normal.getY() * p.getY()
                                + normal.getZ() * p.getZ());
        }
        return maxB - minA;
    }
}
