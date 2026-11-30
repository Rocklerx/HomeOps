/*
 * Minimal stand-in for Microsoft's vswhere.exe used by the HomeOps build
 * toolchain. Flutter's build tooling asks vswhere where the MSVC compiler
 * lives; this machine has a portable MSVC (no Visual Studio installer, no
 * admin rights), so this program reports that portable toolchain as a
 * Visual Studio 2022 Build Tools instance. It ignores all arguments.
 *
 * The installation path is compiled in via /DHOMEOPS_MSVC_ROOT=...
 */
#include <stdio.h>

#ifndef HOMEOPS_MSVC_ROOT
#error HOMEOPS_MSVC_ROOT must be defined
#endif

/* Prints s as a JSON string body (escapes backslashes and quotes). */
static void json_escaped(const char *s) {
  for (; *s; ++s) {
    if (*s == '\\' || *s == '"') putchar('\\');
    putchar(*s);
  }
}

int main(int argc, char **argv) {
  (void)argc;
  (void)argv;
  printf("[{\"instanceId\":\"homeops-portable-msvc\","
         "\"installDate\":\"2026-11-27T00:00:00Z\","
         "\"installationName\":\"VisualStudio/17.14.0+homeops\","
         "\"installationPath\":\"");
  json_escaped(HOMEOPS_MSVC_ROOT);
  printf("\","
         "\"installationVersion\":\"17.14.36000.0\","
         "\"productId\":\"Microsoft.VisualStudio.Product.BuildTools\","
         "\"isComplete\":true,\"isLaunchable\":true,\"isPrerelease\":false,\"isRebootRequired\":false,"
         "\"displayName\":\"Portable MSVC 14.44 (HomeOps toolchain)\","
         "\"catalog\":{\"productDisplayVersion\":\"17.14.0\"}}]\n");
  return 0;
}
