#+build linux
package process

import "core:c"

// Linux details for the POSIX core (platform_posix.odin).

// ioctl numbers for terminal window size and controlling-terminal attach on Linux.
TIOCSWINSZ :: c.ulong(0x5414)
TIOCSCTTY :: c.ulong(0x540E)

