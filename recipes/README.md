# Recipes

One folder per package that needs something of its own on illumos:

- `NAME/patches/`: source patches, as `.patch` files, or `.sed` scripts whose
  first line is `# file: PATH`. Each says why it is needed. A patch is under the
  license of the source it changes.
- `NAME/PKGBUILD`: a recipe to use instead of OpenSun OS 1.x's.

Every other recipe comes unchanged from
[abdonmorales/voltos](https://github.com/abdonmorales/voltos), at the commit
named in [`build.yml`](../.github/workflows/build.yml).
[SunPort](https://github.com/moralesresearch/SunPort) builds them and explains
the finished files. [`build-list.txt`](../build-list.txt) lists what to build.
