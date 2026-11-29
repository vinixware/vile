#ifndef VILE_PORT_STANDARD_H
#define VILE_PORT_STANDARD_H
#ifdef _WIN32
#include <errno.h>
#include <stdio.h>
#include <io.h>
#include <fcntl.h>
/* A duplicate has its own CRT translation flags. Never change the process
   standard descriptor's mode, and close only the duplicate owned by the port. */
static int vile_binary_standard_duplicate(int standard) {
    int copy = _dup(standard);
    if (copy < 0) return -(errno ? errno : EIO);
    if (_setmode(copy, _O_BINARY) < 0) {
        int saved = errno ? errno : EIO;
        _close(copy);
        return -saved;
    }
    return copy;
}
/* Keep stdin's existing FILE read-ahead. The temporary descriptor mode is
   confined to this locked C call; no V allocation or callback can run here. */
static int vile_binary_standard_read(void *bytes, unsigned int length) {
    if (!length) return 0;
    _lock_file(stdin);
    int fd = _fileno(stdin);
    int previous = _setmode(fd, _O_BINARY);
    if (previous < 0) {
        int saved = errno ? errno : EIO;
        _unlock_file(stdin);
        return -saved;
    }
    size_t count = _fread_nolock(bytes, 1, length, stdin);
    int saved = count == 0 && ferror(stdin) ? (errno ? errno : EIO) : 0;
    if (saved) clearerr(stdin);
    int restored = _setmode(fd, previous);
    if (restored < 0 && count == 0 && !saved) saved = errno ? errno : EIO;
    _unlock_file(stdin);
    return saved ? -saved : (int)count;
}
#endif
#endif
