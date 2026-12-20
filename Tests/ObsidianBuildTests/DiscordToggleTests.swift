import Foundation
import Testing
@testable import ObsidianBuild
import ObsidianCore

@Test func discordToggleChangesOnlyTheMacConnectionAndForgetsActivityOnExit() throws {
    // Build the actual relay with socket pairs in place of Wine and Discord. No profile or live sockets.
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let patch = root.appending(path: "patches/cx26/037-winemac-discord-rpc.patch")
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let tools = Tools()
    let driver = "dlls/winemac.drv"
    try tools.run("/usr/bin/git", ["apply", "--include=\(driver)/discord_relay.*", patch.path], in: scratch)
    try Files.write(#"""
        #include "discord_relay.h"
        #include <poll.h>
        #include <stdio.h>
        #include <stdlib.h>
        #include <string.h>
        #include <sys/socket.h>
        #include <unistd.h>
        #define CHECK(e) do { if (!(e)) { fprintf(stderr, "Line %d: %s\n", __LINE__, #e); exit(1); } } while (0)
        static int requests[2];

        int macdrv_open_discord(void)
        {
            int pair[2];
            CHECK(!socketpair(AF_UNIX, SOCK_STREAM, 0, pair));
            CHECK(write(requests[1], pair, sizeof(int)) == sizeof(int));
            return pair[1];
        }

        static void send_frame(int fd, uint32_t op, const char *text)
        {
            uint32_t header[] = {op, (uint32_t)strlen(text)};
            CHECK(write(fd, header, 3) == 3);
            CHECK(write(fd, (char *)header + 3, 5) == 5);
            CHECK(write(fd, text, header[1]) == header[1]);
        }

        static void expect_frame(int fd, uint32_t op, const char *text)
        {
            uint32_t header[2];
            char buf[256];
            CHECK(recv(fd, header, 8, MSG_WAITALL) == 8);
            CHECK(header[0] == op && header[1] == strlen(text) && header[1] <= sizeof(buf));
            CHECK(recv(fd, buf, header[1], MSG_WAITALL) == header[1]);
            CHECK(!memcmp(buf, text, header[1]));
        }

        static void expect_closed(int fd)
        {
            char byte;
            CHECK(read(fd, &byte, 1) == 0);
            close(fd);
        }

        int main(void)
        {
            int pair[2], client;
            const char *hello = "{\"v\":1,\"client_id\":\"123\"}", *ready = "{\"evt\":\"READY\"}";
            const char *first = "{\"cmd\":\"SET_ACTIVITY\",\"args\":{\"activity\":{\"state\":\"one\"}}}";
            const char *latest = "{\"cmd\":\"SET_ACTIVITY\",\"args\":{\"activity\":{\"state\":\"two\"}}}";
            alarm(10);
            CHECK(!pipe(requests));
            struct pollfd request = {requests[0], POLLIN, 0};
            CHECK(!socketpair(AF_UNIX, SOCK_STREAM, 0, pair));
            int game = pair[0];
            macdrv_discord_game(10, true);
            macdrv_discord_attach(pair[1]);

            send_frame(game, 0, hello);
            send_frame(game, 3, "{}");
            expect_frame(game, 4, "{}");
            CHECK(!poll(&request, 1, 0));
            macdrv_set_discord_enabled(true);
            CHECK(read(requests[0], &client, sizeof(int)) == sizeof(int));
            expect_frame(client, 0, hello);
            send_frame(client, 1, ready);
            expect_frame(game, 1, ready);
            send_frame(game, 1, first);
            expect_frame(client, 1, first);

            macdrv_set_discord_enabled(false);
            expect_closed(client);
            send_frame(game, 1, latest);
            send_frame(game, 1, "{\"cmd\":\"SUBSCRIBE\"}");
            send_frame(game, 3, "{}");
            expect_frame(game, 4, "{}");
            CHECK(!poll(&request, 1, 0));
            macdrv_discord_game(11, false); /* AlphaGuard */
            macdrv_set_discord_enabled(true);
            for (int i = 0; i < 3; i++)
            {
                CHECK(read(requests[0], &client, sizeof(int)) == sizeof(int));
                expect_frame(client, 0, hello);
                send_frame(client, 1, ready);
                expect_frame(client, 1, latest);
                macdrv_set_discord_enabled(false);
                macdrv_set_discord_enabled(true);
                expect_closed(client);
            }
            CHECK(read(requests[0], &client, sizeof(int)) == sizeof(int));
            expect_frame(client, 0, hello);
            macdrv_discord_game(10, false);
            expect_closed(game);
            expect_closed(client);
            macdrv_set_discord_enabled(false);
            macdrv_set_discord_enabled(true);
            CHECK(!poll(&request, 1, 100));
        }
        """#, to: scratch.appending(path: "toggle.c"))
    try tools.run("/usr/bin/xcrun", ["clang", "-Wall", "-Werror", "-I\(driver)", "toggle.c",
                                     "\(driver)/discord_relay.m", "-framework", "Foundation", "-o", "toggle"], in: scratch)
    try tools.run(scratch.appending(path: "toggle").path, [], in: scratch)
}
