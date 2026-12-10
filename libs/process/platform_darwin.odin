#+build darwin
package process

import "core:c"

// macOS details for the POSIX core (platform_posix.odin).

// ioctl numbers for terminal window size and controlling-terminal attach on Darwin.
TIOCSWINSZ :: c.ulong(0x80087467)
TIOCSCTTY :: c.ulong(0x20007461)

