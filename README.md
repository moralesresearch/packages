# OpenSun OS packages

The software packages of [OpenSun OS](https://github.com/moralesresearch/opensun-os)
2.0, for illumos on x86_64: how they are published, and the website to browse
them. In early development: use it on test machines only.

Packages use IPS, the packaging system illumos inherited from OpenSolaris
(`pkg`). The publisher is `opensun-os`. Not `opensun`: an unrelated illumos
system uses that name.

| Folder | Holds |
| --- | --- |
| [`recipes/`](recipes/) | Our patches and recipes; `build-list.txt` names the packages to build |
| [`tests/`](tests/) | Checks of built programs. Firefox has its own workflow, because it takes about three hours, and is not published yet |
| [`ips/`](ips/) | Turns built packages into an IPS repository, and that into plain files for GitHub Pages. `actions/` adds the users, folders and file modes a package needs |
| [`web/`](web/) | The website, made from that repository |

A new version of the site keeps the newest version of every package that was
published before. If a package is built again without a new version, it gets a
higher last number by itself, so `pkg update` sees it.

Libraries that come from pkgsrc are published without manuals, headers and
tests: `pkg` asks for every file separately, and GitHub Pages refuses a client
that asks for too many at once. [`ips/pkg/`](ips/pkg/) holds the change to
`pkg` that makes it ask more slowly, and wait and go on if it is refused; with
an unchanged `pkg`, run the same command again after five minutes.

They are built by [SunPort](https://github.com/moralesresearch/SunPort), our
package porter.

## License

What this project writes is under the [CDDL 1.0](LICENSE), the license illumos
uses, unless a file says otherwise. Recipes and patches for other people's
software are under the license of the software they build or change, and each
package keeps its own license.
