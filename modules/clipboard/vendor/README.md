# omacast clipboard model

`ClipboardHistory.js` is an unmodified copy of `core/ClipboardHistory.js` from [typecraft-dev/oma-cast at 2c388c7](https://github.com/typecraft-dev/oma-cast/tree/2c388c71e8d40ff6a4f1f9dcfb642ac2215df81a). See [`LICENSES/omacast.txt`](../../../LICENSES/omacast.txt).

Omashell owns the picker, private storage and Wayland transport. The upstream model owns categories, deduplication, pin order, retention and action descriptions. To update it, compare the upstream diff, copy the file unchanged, update this pin and the checksum, then run the clipboard tests and `./lint.sh`.
