/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

/* On macOS, Gecko restarts by running
 *
 *   updater.app/Contents/MacOS/org.mozilla.updater --openAppBundle <app> <args>
 *
 * so that the old process can exit before the new one starts. See
 * CommandLineServiceMac::SetupMacCommandLine. Without the updater, nothing
 * would start the application again. This program has the same name and only
 * does that. It cannot install updates. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define EXECUTABLE "/Contents/MacOS/" MOZ_APP_NAME

int main(int argc, char** argv) {
  pid_t parent = getppid();

  if (argc < 3 || strcmp(argv[1], "--openAppBundle") != 0) {
    fprintf(stderr, "usage: %s --openAppBundle <app> [arguments]\n", argv[0]);
    return 1;
  }

  /* The new process needs the profile, and the user should not see two Dock
   * icons. Do not wait forever if the old process hangs. This process gets
   * another parent when the old one exits. */
  for (int i = 0; i < 600 && parent > 1 && getppid() == parent; i++) {
    usleep(50 * 1000);
  }

  size_t length = strlen(argv[2]);
  while (length > 1 && argv[2][length - 1] == '/') {
    length--;
  }
  char* path = malloc(length + sizeof(EXECUTABLE));
  if (!path) {
    return 1;
  }
  memcpy(path, argv[2], length);
  memcpy(path + length, EXECUTABLE, sizeof(EXECUTABLE));

  /* argv ends with a null pointer, so the rest can be passed on as it is. */
  argv[2] = path;
  execv(path, argv + 2);
  perror(path);
  return 1;
}
