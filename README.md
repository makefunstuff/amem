# amem

Local, project-scoped memory for coding agents, written in Zig.

The first part of the Zig port resolves the current project across checkouts and machines. SSH and HTTPS origins for the same repository map to a common scope. The port is in progress.

## Build and test

Use Zig 0.15.2 or 0.16.0, Git, Make, and system SQLite with its development headers. On macOS, install the Xcode command line tools. On Linux, install your distribution's SQLite development package.

~~~sh
make
make test
./amem scope
~~~

Keep your notebook, model weights, SSH configuration and agent logs outside this checkout.
