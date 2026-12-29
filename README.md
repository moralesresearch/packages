# OpenSun OS packages

The software packages of [OpenSun OS](https://github.com/moralesresearch/opensun-os)
2.0, for illumos on x86_64: how they are published, and the website to browse
them. In early development; do not point a system at it yet.

Packages use IPS, the packaging system illumos inherited from OpenSolaris
(`pkg`). The publisher is `opensun-os`. Not `opensun`: an unrelated illumos
system uses that name.

| Folder | Holds |
| --- | --- |
| [`recipes/`](recipes/) | Our patches and recipes; `build-list.txt` names the packages to build |
| [`ips/`](ips/) | Turns built packages into an IPS repository, and that into plain files for GitHub Pages |
| [`web/`](web/) | The website, made from that repository |

They are built by [SunPort](https://github.com/moralesresearch/SunPort), our
package porter.

## License

What this project writes is under the [CDDL 1.0](LICENSE), the license illumos
uses, unless a file says otherwise. Recipes and patches for other people's
software are under the license of the software they build or change, and each
package keeps its own license.
