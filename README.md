# biscuit-apk

A signed [apk](https://wiki.alpinelinux.org/wiki/Alpine_Package_Keeper) package
feed for the postmarketOS port of the **Amazon Echo Dot 2nd generation**
(2016, codename `biscuit`, model RS03QR).

The packages here are installed on top of a stock postmarketOS edge rootfs, so
they work on any Echo Dot 2 running pmOS — not just the device they were built
on. Nothing in the feed is device-serial specific.

## Using the feed

The feed is served by GitHub Pages from the `gh-pages` branch of this
repository:

```
https://liamtw22.github.io/biscuit-apk/edge
```

On the device, install the public key and add the repository:

```sh
wget -O /etc/apk/keys/biscuit-apk.rsa.pub \
  https://liamtw22.github.io/biscuit-apk/biscuit-apk.rsa.pub
echo 'https://liamtw22.github.io/biscuit-apk/edge' >> /etc/apk/repositories
apk update
```

`apk` appends `/<arch>/APKINDEX.tar.gz` to that URL itself, so the repository
line stops at `/edge`. The index is signed; installing the public key first is
what lets `apk add` work without `--allow-untrusted`.

Only this one key is needed. The `.apk` files are signed by the build machine's
own key, but `apk` verifies each package against the checksum recorded in the
signed index rather than against the package's own signature, so the build key
does not have to be trusted. Verified on apk-tools 3.0.8: with no keys trusted
the index is rejected as `UNTRUSTED signature`, with only this key trusted the
packages install, and a package altered after indexing is refused.

From `6-r230` onward neither step is needed on a device that already has the
core package: it ships this key at `/usr/share/biscuit/biscuit-apk.rsa.pub`, and
the `biscuit-persist` service copies it into `/etc/apk/keys/` and adds the
repository line on every boot. That matters because flashing an update replaces
the rootfs, which is where both of them live - without it a device would quietly
stop seeing its own updates.

## What is in the feed

| Package | Contents |
| --- | --- |
| `device-amazon-biscuit` | Core device support: audio, the LED ring, Wi-Fi and Bluetooth bring-up, the `:8080` settings page, persistence and time sync. A device with only this is a working Bluetooth speaker with a web UI. |
| `device-amazon-biscuit-voice` | Wake word detection and a Home Assistant voice satellite. |
| `device-amazon-biscuit-sendspin` | The [Sendspin](https://github.com/Sendspin/sendspin-cli) player and the music visualiser that drives the ring. |
| `device-amazon-biscuit-pulseaudio` | Configuration, pulled in automatically if PulseAudio is installed. |
| `device-amazon-biscuit-nonfree-firmware` | No firmware: only the list that tells `mkinitfs` to put the owner's own imported firmware into the initramfs. |
| `linux-amazon-biscuit` | The kernel. Source: [liamtw22/linux-mtk](https://github.com/liamtw22/linux-mtk/tree/biscuit-7.3.10), branch `biscuit-7.3.10` (v1.0.1's: branch `biscuit-r247`); the release page also carries a complete source archive. |

The two applications are independent - install either, both or neither:

```sh
apk add device-amazon-biscuit            # the device
apk add device-amazon-biscuit-voice      # + voice assistant
apk add device-amazon-biscuit-sendspin   # + music speaker
```

Both depend on the core package at the *same* pkgrel, so upgrade them together.

Since v1.1 the feed also holds the whole of v1.0.1 (`6-r342`), on purpose. An
Echo on v1.0 with one of the applications cannot take v1.1 with "Update all" in
one step: it goes to v1.0.1 first, and to v1.1 with the next "Update all".

## What is deliberately not here

No Amazon assets. The LED ring runs on effects generated at runtime, and the
beamformer weights are computed from the measured microphone geometry under a
diffuse-field noise model rather than copied from anywhere. No earcons ship at
all: with the voice assistant installed the device uses that project's own
sounds, and without it it stays silent until its owner extracts stock sounds
from their own hardware into `/opt/persist/earcon`.

Stock's microphone tuning is still selectable, but only on a device whose owner
has imported the coefficient files from their own stock partition. Those files
are Amazon's and are never redistributed here.

## Verifying a download

```sh
apk verify device-amazon-biscuit-sendspin-*.apk
```

`APKINDEX.tar.gz` is signed with the key committed here as
`biscuit-apk.rsa.pub`, and every package's checksum is recorded in it. The
key's SHA-256 is printed by:

```sh
sha256sum biscuit-apk.rsa.pub
```

## Installing without a network

A device that cannot reach GitHub - no route, a locked-down network, or a first
boot before Wi-Fi is configured - can still install everything. The feed
directory is already a valid apk repository, so the offline bundle is the same
tree with the key beside it:

```sh
tools/make-offline-bundle.sh /path/to/built/feed biscuit-apk-offline.tar.gz
```

Copy the unpacked bundle to the device and follow its `INSTALL.txt`: install
the key, then `apk add --repository "$PWD/edge" <package>`. Verified on hardware
with every network repository disabled - and verified to REFUSE the repository
as `UNTRUSTED signature` when the key is not installed first, so the offline
path does not quietly teach `--allow-untrusted`.

## Repository layout

`main` holds only this README, the public key and the publishing script — it
stays a few kilobytes so cloning it is cheap.

The feed itself lives on the orphan branch `gh-pages`, which is **replaced by a
single fresh commit on every publish**. Package binaries therefore never
accumulate in history: a clone of the feed costs one copy of the current
packages (about 125 MB) no matter how many releases have been made.

To publish a newly built feed:

```sh
tools/publish-feed.sh /path/to/built/feed
```

The feed folder may hold a `notes/` folder with one `<release>.md` per release
(`tools/ci/feed.sh` in pmaports-biscuit writes it). The script publishes those
files to `notes/` beside `edge/` on the site, which is where the Echo looks for
the notes of a waiting update (one folder above its `.../edge` repository
line). Because the branch is replaced on every publish, the notes already on
the branch are carried over; a file with the same name is replaced. The script
refuses, and publishes nothing, for a file that is not named like a release
(`v1.1.md`, `v1.0.1.md`) or is empty or over 65,536 bytes, the size the Echo
itself refuses. A feed folder with no `notes/` folder publishes as before, and
`NOTES=0` skips the folder (earlier notes are still kept).

## Building the packages

The packages are built from
[pmaports-biscuit](https://github.com/liamtw22/pmaports-biscuit) with
`pmbootstrap`. This repository only distributes the results.
