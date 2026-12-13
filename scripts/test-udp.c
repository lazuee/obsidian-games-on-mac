/* Exercise the built-in Winsock DLL and ntdll together. Only the local loopback is used. */
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mstcpip.h>
#include <stdio.h>
#include <stdlib.h>

#ifndef SIO_UDP_NETRESET
#define SIO_UDP_NETRESET _WSAIOW(IOC_VENDOR, 15)
#endif

#define CHECK(test) do { if (!(test)) { \
    printf("FAIL line %d: %s (Winsock %d)\n", __LINE__, #test, WSAGetLastError()); \
    exit(1); \
} } while (0)

static int get_option(SOCKET s, int level, int option)
{
    /* Wine 11's ws2_32 returns IPV6_V6ONLY as a single byte. */
    int value = 0, size = sizeof(value);
    CHECK(!getsockopt(s, level, option, (char *)&value, &size));
    CHECK(size == sizeof(value) || (level == IPPROTO_IPV6 && option == IPV6_V6ONLY && size == 1));
    return value;
}

static void set_option(SOCKET s, int level, int option, int value)
{
    CHECK(!setsockopt(s, level, option, (const char *)&value, sizeof(value)));
    CHECK(get_option(s, level, option) == value);
}

/* An IPv4 request must not change the IPv6 hop limit on unrelated sockets. */
static void check_untranslated(int type, int v6only)
{
    int ttl = 200;
    SOCKET s = socket(AF_INET6, type, 0);
    CHECK(s != INVALID_SOCKET);
    set_option(s, IPPROTO_IPV6, IPV6_V6ONLY, v6only);
    set_option(s, IPPROTO_IPV6, IPV6_UNICAST_HOPS, 51);
    setsockopt(s, IPPROTO_IP, IP_TTL, (const char *)&ttl, sizeof(ttl));
    CHECK(get_option(s, IPPROTO_IPV6, IPV6_UNICAST_HOPS) == 51);
    closesocket(s);
}

int main(void)
{
    WSADATA wsa;
    SOCKET sender, receiver;
    struct sockaddr_in6 addr = {0};
    struct sockaddr_in local = {0};
    DWORD off = 0, bytes;
    int len = sizeof(local), timeout = 2000, invalid = 256;
    char data;

    CHECK(!WSAStartup(MAKEWORD(2, 2), &wsa));
    sender = socket(AF_INET6, SOCK_DGRAM, 0);
    CHECK(sender != INVALID_SOCKET);
    set_option(sender, IPPROTO_IPV6, IPV6_V6ONLY, 0);
    addr.sin6_family = AF_INET6;
    CHECK(!bind(sender, (struct sockaddr *)&addr, sizeof(addr)));
    CHECK(!WSAIoctl(sender, SIO_UDP_NETRESET, &off, sizeof(off), NULL, 0, &bytes, NULL, NULL));
    CHECK(get_option(sender, IPPROTO_IP, IP_TTL) > 0);
    CHECK(get_option(sender, IPPROTO_IP, IP_MULTICAST_TTL) == 1);
    CHECK(get_option(sender, IPPROTO_IP, IP_DONTFRAGMENT) == 0);
    set_option(sender, IPPROTO_IP, IP_DONTFRAGMENT, 1);
    set_option(sender, IPPROTO_IP, IP_TTL, 200);
    set_option(sender, IPPROTO_IP, IP_MULTICAST_TTL, 4);
    set_option(sender, IPPROTO_IP, IP_MULTICAST_LOOP, 0);
    CHECK(setsockopt(sender, IPPROTO_IP, IP_TTL, (const char *)&invalid, sizeof(invalid)) == SOCKET_ERROR);
    CHECK(WSAGetLastError() == WSAEINVAL);

    receiver = socket(AF_INET, SOCK_DGRAM, 0);
    CHECK(receiver != INVALID_SOCKET);
    CHECK(!setsockopt(receiver, SOL_SOCKET, SO_RCVTIMEO, (const char *)&timeout, sizeof(timeout)));
    set_option(receiver, IPPROTO_IP, IP_TTL, 77);
    local.sin_family = AF_INET;
    local.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(!bind(receiver, (struct sockaddr *)&local, len));
    CHECK(!getsockname(receiver, (struct sockaddr *)&local, &len));
    addr.sin6_port = local.sin_port;
    CHECK(inet_pton(AF_INET6, "::ffff:127.0.0.1", &addr.sin6_addr) == 1);
    CHECK(sendto(sender, "x", 1, 0, (struct sockaddr *)&addr, sizeof(addr)) == 1);
    CHECK(recv(receiver, &data, 1, 0) == 1 && data == 'x');
    closesocket(receiver);
    closesocket(sender);
    check_untranslated(SOCK_STREAM, 0);
    check_untranslated(SOCK_DGRAM, 1);
    WSACleanup();
    return 0;
}
