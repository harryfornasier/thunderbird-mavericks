/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

/* CCRandomGenerateBytes for systems before OS X 10.10. Rust's standard library
 * uses it. MacPorts Legacy Support only has a renamed version that its authors
 * mark as insecure. This one uses the system's generator directly. */

#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <unistd.h>

int32_t CCRandomGenerateBytes(void* bytes, size_t count);

enum { kSuccess = 0, kParamError = -4300, kRNGFailure = -4307 };

int32_t CCRandomGenerateBytes(void* bytes, size_t count) {
  if (!count) {
    return kSuccess;
  }
  if (!bytes) {
    return kParamError;
  }

  int fd;
  do {
    fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  } while (fd < 0 && errno == EINTR);
  if (fd < 0) {
    return kRNGFailure;
  }

  uint8_t* p = bytes;
  while (count) {
    ssize_t n = read(fd, p, count);
    if (n < 0 && errno == EINTR) {
      continue;
    }
    if (n <= 0) {
      close(fd);
      return kRNGFailure;
    }
    p += n;
    count -= (size_t)n;
  }
  close(fd);
  return kSuccess;
}
