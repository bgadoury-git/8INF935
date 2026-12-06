// ==========================================
// A region is split again while it holds more than maxItemsPerLeaf objects.
// An object crossing the split plane goes to both sides
// ==========================================

// ==========================================
// One node of the tree
// ==========================================
class KdNode {
    float[] boundsMin = new float[3];   // min corner of the node region (AABB)
    float[] boundsMax = new float[3];   // max corner
    int     depth;

    int     axis  = -1;   // split axis, -1 means leaf
    float   split;        // coordinate of the split plane
    KdNode  low, high;    // llow: side ≤ split; high: side ≥ split

    ArrayList<BroadPhaseEntry> items;   // leaves only

    KdNode(float[] mn, float[] mx, int depth) {
        for (int i = 0; i < 3; i++) { boundsMin[i] = mn[i]; boundsMax[i] = mx[i]; }
        this.depth = depth;
    }

    boolean isLeaf() { return axis < 0; }
}

// ==========================================
// KdTree
// ==========================================
class KdTree {
    int     maxItemsPerLeaf = 2;      
    int     maxDepth        = 8;      
    boolean useMedianSplit  = true;   // true: object median; false: region midpoint

    KdNode root;

    // ---- HUD ----
    int nodeCount   = 0;
    int leafCount   = 0;
    int treeDepth   = 0;
    int sphereTests = 0;

    // Rebuild the whole tree from entries (once per physics step)
    void build(ArrayList<BroadPhaseEntry> entries, float[] worldMin, float[] worldMax) {
        nodeCount = 0;
        leafCount = 0;
        treeDepth = 0;
        root = buildNode(new ArrayList<BroadPhaseEntry>(entries), worldMin, worldMax, 0);
    }

    // Recursively build a node
    KdNode buildNode(ArrayList<BroadPhaseEntry> list, float[] mn, float[] mx, int depth) {
        KdNode node = new KdNode(mn, mx, depth);
        nodeCount++;
        treeDepth = Math.max(treeDepth, depth);

        // Few enough objects or too deep → leaf
        if (list.size() <= maxItemsPerLeaf || depth >= maxDepth) {
            return makeLeaf(node, list);
        }

        // Smallest object diameter: once a cell is smaller, cutting only makes objects span more cells
        float minDiameter = Float.MAX_VALUE;
        for (BroadPhaseEntry e : list) minDiameter = Math.min(minDiameter, 2.0f * e.sphere.radius);

        // Axis cycles with depth: x, y, z, x, …; if cutting this axis is useless, try the next one
        ArrayList<BroadPhaseEntry> lowList  = null;
        ArrayList<BroadPhaseEntry> highList = null;
        int   axis  = -1;
        float split = 0;
        for (int k = 0; k < 3 && axis < 0; k++) {
            int a = (depth + k) % 3;
            if (mx[a] - mn[a] < minDiameter) continue;   // cell already smaller than the objects

            float s = chooseSplit(list, a, mn[a], mx[a]);

            // Distribute objects; those crossing the split plane go to both sides
            ArrayList<BroadPhaseEntry> lo = new ArrayList<BroadPhaseEntry>();
            ArrayList<BroadPhaseEntry> hi = new ArrayList<BroadPhaseEntry>();
            int lowOnly = 0, highOnly = 0;
            for (BroadPhaseEntry e : list) {
                boolean inLow  = e.sphere.getMin(a) <= s;
                boolean inHigh = e.sphere.getMax(a) >= s;
                if (inLow)  lo.add(e);
                if (inHigh) hi.add(e);
                if (inLow && !inHigh) lowOnly++;
                if (inHigh && !inLow) highOnly++;
            }

            // Median split: each side needs an object of its own, otherwise the cut separates no pair
            // Midpoint split: accepted unless every object crosses it (shrinks the region like an octree)
            boolean useful = useMedianSplit ? (lowOnly > 0 && highOnly > 0)
                                            : (lowOnly + highOnly > 0);
            if (useful) { axis = a; split = s; lowList = lo; highList = hi; }
        }

        // No axis gives a useful cut → stop here as a leaf
        if (axis < 0) {
            return makeLeaf(node, list);
        }

        node.axis  = axis;
        node.split = split;

        float[] lowMax  = mx.clone();  lowMax[axis]  = split;
        float[] highMin = mn.clone();  highMin[axis] = split;
        node.low  = buildNode(lowList,  mn,      lowMax, depth + 1);
        node.high = buildNode(highList, highMin, mx,     depth + 1);
        return node;
    }

    KdNode makeLeaf(KdNode node, ArrayList<BroadPhaseEntry> list) {
        node.axis  = -1;
        node.items = list;
        leafCount++;
        return node;
    }

    // Choose the split coordinate, clamped inside the node region (children must not have negative size)
    float chooseSplit(ArrayList<BroadPhaseEntry> list, int axis, float lo, float hi) {
        float split;
        if (useMedianSplit) {
            float[] c = new float[list.size()];
            for (int i = 0; i < c.length; i++) c[i] = list.get(i).sphere.coord(axis);
            java.util.Arrays.sort(c);
            int m = c.length / 2;
            split = (c.length % 2 == 1) ? c[m] : 0.5f * (c[m - 1] + c[m]);
        } else {
            split = 0.5f * (lo + hi);
        }
        return Math.max(lo, Math.min(hi, split));
    }

    // Walk every leaf, test sphere vs sphere for each pair inside it, write results to out
    void collectPairs(ArrayList<PotentialContact> out) {
        sphereTests = 0;
        java.util.HashSet<Long> seen = new java.util.HashSet<Long>();
        collectPairsRec(root, out, seen);
    }

    void collectPairsRec(KdNode node, ArrayList<PotentialContact> out, java.util.HashSet<Long> seen) {
        if (node == null) return;
        if (!node.isLeaf()) {
            collectPairsRec(node.low,  out, seen);
            collectPairsRec(node.high, out, seen);
            return;
        }
        ArrayList<BroadPhaseEntry> it = node.items;
        for (int i = 0; i < it.size(); i++) {
            for (int j = i + 1; j < it.size(); j++) {
                BroadPhaseEntry a = it.get(i);
                BroadPhaseEntry b = it.get(j);
                if (!seen.add(pairKey(a.id, b.id))) continue;   // 这对已经测过 / pair already tested
                sphereTests++;
                if (a.sphere.overlaps(b.sphere)) {
                    out.add(new PotentialContact(a.body, a.primitive, b.body, b.primitive));
                }
            }
        }
    }

    // Pack two ids into one order-independent 64-bit key
    long pairKey(int idA, int idB) {
        int lo = Math.min(idA, idB);
        int hi = Math.max(idA, idB);
        return ((long) lo << 32) | (hi & 0xffffffffL);
    }

    // ==========================================
    // Debug draw: wireframe of the root region + every split plane (x red, y green, z blue)
    // ==========================================
    void draw() {
        if (root == null) return;
        drawBoxOutline(root.boundsMin, root.boundsMax);
        // Translucent planes don't write depth, otherwise a front plane would hide the ones behind it
        hint(DISABLE_DEPTH_MASK);
        drawNode(root);
        hint(ENABLE_DEPTH_MASK);
    }

    void drawNode(KdNode node) {
        if (node == null || node.isLeaf()) return;

        int u = (node.axis + 1) % 3;
        int v = (node.axis + 2) % 3;
        float[][] quad = new float[4][3];
        float[] us = { node.boundsMin[u], node.boundsMax[u], node.boundsMax[u], node.boundsMin[u] };
        float[] vs = { node.boundsMin[v], node.boundsMin[v], node.boundsMax[v], node.boundsMax[v] };
        for (int k = 0; k < 4; k++) {
            quad[k][node.axis] = node.split;
            quad[k][u] = us[k];
            quad[k][v] = vs[k];
        }

        float fade = 1.0f / (1.0f + 0.35f * node.depth);
        int r = (node.axis == 0) ? 255 : 60;
        int g = (node.axis == 1) ? 255 : 60;
        int b = (node.axis == 2) ? 255 : 60;

        stroke(r, g, b, 220 * fade);
        strokeWeight(1.5f);
        fill(r, g, b, 35 * fade);
        beginShape(QUADS);
        for (int k = 0; k < 4; k++) vertex(quad[k][0], quad[k][1], quad[k][2]);
        endShape();

        drawNode(node.low);
        drawNode(node.high);
    }

    void drawBoxOutline(float[] mn, float[] mx) {
        pushMatrix();
        translate(0.5f * (mn[0] + mx[0]), 0.5f * (mn[1] + mx[1]), 0.5f * (mn[2] + mx[2]));
        noFill();
        stroke(255, 255, 255, 110);
        strokeWeight(1.0f);
        box(mx[0] - mn[0], mx[1] - mn[1], mx[2] - mn[2]);
        popMatrix();
    }
}
