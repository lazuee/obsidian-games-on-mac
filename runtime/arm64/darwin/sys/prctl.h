#pragma once

#include <cerrno>

// FEX probes Linux-only CPU controls and VMA naming through prctl. Darwin
// provides none of those requests. Never report an unsupported feature as enabled.
inline int prctl(int, ...) noexcept {
    errno = ENOTSUP;
    return -1;
}
