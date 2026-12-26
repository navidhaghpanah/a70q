# Android A70 Asterisk investigation (not a supported build yet)

The A70 kernel work and the native Linux Asterisk package are separate from an
Android userspace port. This document records the remaining compatibility work;
it is not installation instructions for an untested binary.

## What is known

- The A70 kernel is ARM64 Linux 4.14 and its SIP conntrack/NAT helpers are being
  enabled in the kernel configuration.
- Asterisk 20.22.0 is pinned for native GNU/Linux builds. Its upstream README
  lists GNU/Linux support, not Android/Bionic support.
- Android NDK documentation describes Clang cross-compilation for Autoconf/Make
  projects. That establishes possible build mechanics only; it does not establish
  Asterisk runtime compatibility with Bionic or an Android device.

## Required investigation

1. Pin an Android NDK and record its exact version and the A70 Android API
   level. Do not mix a host GCC binary with an Android target.
2. Determine whether the selected Asterisk release and all mandatory
   dependencies (libedit, libxml2, SQLite3, UUID, jansson, and PJSIP if used)
   compile and link for `aarch64-linux-android` with Bionic.
3. Resolve runtime differences separately from compilation: Bionic libc,
   Android dynamic linker, filesystem permissions, SELinux, process/service
   lifetime, and available device storage.
4. Build a disposable ARM64 test root and inspect its ELF interpreter,
   dependencies, and module loading before attempting SIP registration.
5. Test on the actual SM-A705FN/A70 with a known-good backup and rollback path.
   Verify SIP registration, authenticated calls, RTP/NAT behavior, and clean
   service shutdown. Compilation alone is not acceptance.

Until those steps are completed and tested, the correct status is **Android
Asterisk port unverified**. The native Linux build script intentionally refuses
Android hosts; no Android Asterisk package is included in this repository.
