import Foundation
import Testing
@testable import ObsidianBuild
import ObsidianCore

@Test func draggingTheGameWindowMakesItSmallerAsWellAsLarger() throws {
    // The driver's own sizing rule, asked for sizes the way macOS asks during a drag.
    let tests = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let root = tests.deletingLastPathComponent()
    let patch = root.appending(path: "patches/011-winemac-scale-window.patch")
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let tools = Tools()
    let driver = "dlls/winemac.drv"
    try tools.run("/usr/bin/git", ["apply", "--include=\(driver)/scaled_drag.h", patch.path], in: scratch)
    try Files.write(#"""
        #include "scaled_drag.h"
        #include <stdio.h>
        #include <stdlib.h>
        #define CHECK(e) do { if (!(e)) fail(__LINE__, #e); } while (0)
        #define SIZE(w, h) CHECK(now.width == w && now.height == h)

        enum handle { SIDE, BOTTOM, CORNER, CORNER_BELOW_DOCK };
        static const CGSize game = {1366, 768}, no_max = {CGFLOAT_MAX, CGFLOAT_MAX};
        static struct scaled_drag drag;
        static CGSize now;
        static double mouse_x, mouse_y;

        static void fail(int line, const char *what)
        {
            fprintf(stderr, "Line %d: %s, but the window is %gx%g\n", line, what, now.width, now.height);
            exit(1);
        }

        static void press(double width, double height)
        {
            now = CGSizeMake(width, height);
            drag = (struct scaled_drag){ now };
            mouse_x = mouse_y = 0;
        }

        /* Moves the mouse to x, y from where it was pressed, about a point at a time. */
        static void move(enum handle handle, double x, double y)
        {
            double from_x = mouse_x, from_y = mouse_y;
            int steps = fmax(fabs(x - from_x), fabs(y - from_y));

            for (int i = 1; i <= steps + 1; i++) /* the last step is the mouse held still */
            {
                double share = fmin((double)i / steps, 1);
                CGSize before = now, asked;

                mouse_x = from_x + (x - from_x) * share;
                mouse_y = from_y + (y - from_y) * share;
                asked = CGSizeMake(drag.start.width + mouse_x, drag.start.height + mouse_y);
                if (handle == BOTTOM) asked.width = now.width;
                if (handle == SIDE || handle == CORNER_BELOW_DOCK) asked.height = now.height;
                now = scaled_drag_size(&drag, game, now, asked, no_max);

                CHECK(fabs(now.height - now.width * game.height / game.width) <= 1);
                if (drag.start.width == game.width) CHECK(fabs(now.width - before.width) <= 4); /* no flicker */
                if (i > steps) CHECK(CGSizeEqualToSize(now, before));
            }
        }

        int main(void)
        {
            press(1366, 768); move(SIDE, -100, 0); SIZE(1266, 712);
            move(SIDE, 100, 0); SIZE(1466, 824);
            press(1366, 768); move(BOTTOM, 0, -50); SIZE(1277, 718);
            move(BOTTOM, 0, 50); SIZE(1455, 818);

            press(1366, 768); move(CORNER, -100, -56); SIZE(1266, 712);
            press(1366, 768); move(CORNER, -100, 0); SIZE(1266, 712);
            press(1366, 768); move(CORNER, 0, -50); SIZE(1277, 718);
            press(1366, 768); move(CORNER, 100, 56); SIZE(1466, 824);
            move(CORNER, -100, -56); SIZE(1266, 712);
            press(1366, 768); move(CORNER, 100, -60); move(CORNER, 100, -50); move(CORNER, 0, 0); SIZE(1366, 768);
            press(1366, 768); move(CORNER_BELOW_DOCK, 100, 56); SIZE(1466, 824);
            move(CORNER_BELOW_DOCK, -100, -56); SIZE(1266, 712);

            press(1366, 768); move(SIDE, -2000, 0); SIZE(683, 384);

            /* Window > Fill left another ratio: going back to the game's must not make the window larger. */
            press(1512, 833); move(CORNER, -10, -6); CHECK(now.width <= 1512 && now.height <= 833);
            press(1512, 833); move(SIDE, -10, 0); CHECK(now.width <= 1512 && now.height <= 833);
        }
        """#, to: scratch.appending(path: "drag.c"))
    try tools.run("/usr/bin/xcrun", ["clang", "-Wall", "-Werror", "-I\(driver)", "drag.c", "-o", "drag"], in: scratch)
    try tools.run(scratch.appending(path: "drag").path, [], in: scratch)
}
