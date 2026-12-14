#include "FEXUnixLib.h"
#include <cstdio>
#include <dlfcn.h>
#include <unistd.h>

using Call = int32_t (*)(void *);
using Entry = FEXUnixLibFunctions;

static bool check(const char *path) {
    void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        std::fprintf(stderr, "%s\n", dlerror());
        return false;
    }
    auto table = static_cast<const Call *>(dlsym(handle, "__wine_unix_call_funcs"));
    FEXUnixLib_GetPID pid{};
    FEXUnixLib_SetHardwareTSOControlArgs tso{true};
    FEXUnixLib_CheckSupportsTPIDRRO_CPU cpu{1};
    // The Windows client considers only 1 a positive CPU-index probe.
    bool ok = table && table[static_cast<size_t>(Entry::GetPID)](&pid) == 0
        && pid.Result == static_cast<uint32_t>(getpid())
        && table[static_cast<size_t>(Entry::SetHardwareTSOControl)](&tso) != 0
        && table[static_cast<size_t>(Entry::CheckSupportsTPIDRRO_CPU)](&cpu) == 0
        && cpu.Result != 1;
    dlclose(handle);
    return ok;
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    for (int i = 1; i < argc; ++i) {
        if (!check(argv[i])) {
            std::fprintf(stderr, "Unix helper ABI check failed: %s\n", argv[i]);
            return 1;
        }
    }
    return 0;
}
