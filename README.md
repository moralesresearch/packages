# OpenSun OS packages

The software packages of [OpenSun OS](https://github.com/moralesresearch/opensun-os)
2.0, for illumos on x86_64: how they are published, and the website to browse
them. In early development; do not point a system at it yet.

Packages use IPS, the packaging system illumos inherited from OpenSolaris
(`pkg`). The publisher is `opensun-os`. Not `opensun`: an unrelated illumos
system uses that name.

| Folder | Holds |
| --- | --- |
| [`ips/`](ips/) | Turns built packages into an IPS repository, and that into plain files for GitHub Pages |

The builder is the [porter](https://github.com/moralesresearch/opensun-os/tree/main/porter)
in the main repository.

What this project writes is under the [MIT license](LICENSE), unless a file
says otherwise. Each package keeps its own license.
