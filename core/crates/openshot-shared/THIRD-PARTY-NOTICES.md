# Third-party notices

Openshot is MIT licensed (see `LICENSE`). The Windows and Linux
apps also contain the software and font listed below, each under its own
licence. The full licence texts are in each project's source distribution.

This file is written by `core/crates/openshot-shared/scripts/notices.py`. Build tools and
procedural macros, which do not end up in the apps, are left out.

## Font

Inter (Regular, Medium, SemiBold and Bold), OFL-1.1, https://github.com/rsms/inter

Copyright (c) 2016 The Inter Project Authors. Licensed under the SIL Open
Font License, Version 1.1.

## Libraries that are not Rust

- OpenH264, BSD-2-Clause, https://github.com/cisco/openh264, compiled into the
  app from its source. Copyright (c) 2013, Cisco Systems.
- GTK 4 and libadwaita (Linux only), LGPL-2.1-or-later. The app uses the ones
  of the system and does not contain them.

## Rust crates

| Crate | Version | Licence | In |
|---|---|---|---|
| adler2 | 2.0.1 | 0BSD OR MIT OR Apache-2.0 | both |
| aes | 0.9.4 | MIT OR Apache-2.0 | Linux |
| aho-corasick | 1.1.5 | Unlicense OR MIT | Windows |
| anyhow | 1.0.105 | MIT OR Apache-2.0 | both |
| arboard | 3.7.0 | MIT OR Apache-2.0 | both |
| arrayref | 0.3.9 | BSD-2-Clause | both |
| arrayvec | 0.7.9 | MIT OR Apache-2.0 | both |
| ashpd | 0.14.3 | MIT | Linux |
| async-broadcast | 0.7.2 | MIT OR Apache-2.0 | Linux |
| async-channel | 2.5.0 | Apache-2.0 OR MIT | Linux |
| async-executor | 1.14.1 | Apache-2.0 OR MIT | Linux |
| async-io | 2.7.0 | Apache-2.0 OR MIT | Linux |
| async-lock | 3.5.0 | Apache-2.0 OR MIT | Linux |
| async-process | 2.6.0 | Apache-2.0 OR MIT | Linux |
| async-signal | 0.2.15 | Apache-2.0 OR MIT | Linux |
| async-task | 4.8.0 | Apache-2.0 OR MIT | Linux |
| atomic-waker | 1.1.2 | Apache-2.0 OR MIT | both |
| aws-lc-rs | 1.20.0 | ISC AND (Apache-2.0 OR ISC) | both |
| aws-lc-sys | 0.48.0 | ISC AND (Apache-2.0 OR ISC) AND Apache-2.0 AND MIT AND BSD-3-Clause AND (Apache-2.0 OR ISC OR MIT) AND (Apache-2.0 OR ISC OR MIT-0) | both |
| base64 | 0.23.1 | MIT OR Apache-2.0 | both |
| bitflags | 2.13.4 | MIT OR Apache-2.0 | both |
| block-buffer | 0.12.3 | MIT OR Apache-2.0 | both |
| block-padding | 0.4.2 | MIT OR Apache-2.0 | Linux |
| blocking | 1.7.0 | Apache-2.0 OR MIT | Linux |
| bytemuck | 1.25.2 | Zlib OR Apache-2.0 OR MIT | both |
| byteorder | 1.5.1 | Unlicense OR MIT | both |
| byteorder-lite | 0.1.0 | Unlicense OR MIT | both |
| bytes | 1.12.2 | MIT | both |
| cairo-rs | 0.22.11 | MIT | Linux |
| cairo-sys-rs | 0.22.9 | MIT | Linux |
| cbc | 0.2.1 | MIT OR Apache-2.0 | Linux |
| cfg-if | 1.0.5 | MIT OR Apache-2.0 | both |
| cipher | 0.5.3 | MIT OR Apache-2.0 | Linux |
| clipboard-win | 5.5.1 | BSL-1.0 | Windows |
| cmov | 0.5.4 | Apache-2.0 OR MIT | Linux |
| concurrent-queue | 2.5.0 | Apache-2.0 OR MIT | Linux |
| const-oid | 0.10.3 | Apache-2.0 OR MIT | both |
| cookie-factory | 0.3.3 | MIT | Linux |
| core_maths | 0.1.1 | MIT | both |
| cosmic-text | 0.19.0 | MIT OR Apache-2.0 | both |
| cpubits | 0.1.1 | MIT OR Apache-2.0 | Linux |
| cpufeatures | 0.3.2 | MIT OR Apache-2.0 | both |
| crc32fast | 1.5.6 | MIT OR Apache-2.0 | both |
| crossbeam-channel | 0.5.17 | MIT OR Apache-2.0 | Linux |
| crossbeam-queue | 0.3.14 | MIT OR Apache-2.0 | Linux |
| crossbeam-utils | 0.8.23 | MIT OR Apache-2.0 | Linux |
| crypto-common | 0.2.2 | MIT OR Apache-2.0 | both |
| ctutils | 0.4.9 | Apache-2.0 OR MIT | Linux |
| deranged | 0.5.9 | MIT OR Apache-2.0 | both |
| device_query | 4.0.1 | MIT | both |
| digest | 0.11.3 | MIT OR Apache-2.0 | both |
| dirs | 6.0.0 | MIT OR Apache-2.0 | both |
| dirs-sys | 0.5.0 | MIT OR Apache-2.0 | both |
| downcast-rs | 1.2.1 | MIT OR Apache-2.0 | Linux |
| endi | 1.1.1 | MIT | Linux |
| enigo | 0.6.1 | MIT | both |
| enumflags2 | 0.7.12 | MIT OR Apache-2.0 | Linux |
| equivalent | 1.0.3 | Apache-2.0 OR MIT | Linux |
| errno | 0.3.15 | MIT OR Apache-2.0 | Linux |
| error-code | 3.4.1 | BSL-1.0 | Windows |
| event-listener | 5.4.2 | Apache-2.0 OR MIT | Linux |
| event-listener-strategy | 0.5.4 | Apache-2.0 OR MIT | Linux |
| fastrand | 2.5.0 | Apache-2.0 OR MIT | Linux |
| fdeflate | 0.3.7 | MIT OR Apache-2.0 | both |
| field-offset | 0.3.8 | MIT OR Apache-2.0 | Linux |
| fixedbitset | 0.5.9 | MIT OR Apache-2.0 | Linux |
| flate2 | 1.2.0 | MIT OR Apache-2.0 | both |
| foldhash | 0.1.5 | Zlib | Linux |
| foldhash | 0.2.0 | Zlib | both |
| font-types | 0.11.3 | MIT OR Apache-2.0 | both |
| font-types | 0.12.7 | MIT OR Apache-2.0 | both |
| fontdb | 0.23.0 | MIT | both |
| form_urlencoded | 1.2.3 | MIT OR Apache-2.0 | both |
| futures-channel | 0.3.34 | MIT OR Apache-2.0 | both |
| futures-core | 0.3.34 | MIT OR Apache-2.0 | both |
| futures-executor | 0.3.34 | MIT OR Apache-2.0 | Linux |
| futures-io | 0.3.34 | MIT OR Apache-2.0 | both |
| futures-lite | 2.7.0 | Apache-2.0 OR MIT | Linux |
| futures-sink | 0.3.34 | MIT OR Apache-2.0 | both |
| futures-task | 0.3.34 | MIT OR Apache-2.0 | both |
| futures-util | 0.3.34 | MIT OR Apache-2.0 | both |
| g2p | 1.2.3 | MIT OR Apache-2.0 | both |
| g2poly | 1.2.3 | MIT OR Apache-2.0 | both |
| gdk-pixbuf | 0.22.11 | MIT | Linux |
| gdk-pixbuf-sys | 0.22.9 | MIT | Linux |
| gdk4 | 0.11.5 | MIT | Linux |
| gdk4-sys | 0.11.5 | MIT | Linux |
| gdk4-x11 | 0.11.5 | MIT | Linux |
| gdk4-x11-sys | 0.11.5 | MIT | Linux |
| gethostname | 1.1.0 | Apache-2.0 | Linux |
| getrandom | 0.4.4 | MIT OR Apache-2.0 | both |
| gif | 0.14.2 | MIT OR Apache-2.0 | both |
| gio | 0.22.11 | MIT | Linux |
| gio-sys | 0.22.11 | MIT | Linux |
| glib | 0.22.11 | MIT | Linux |
| glib-sys | 0.22.11 | MIT | Linux |
| global-hotkey | 0.11.0 | Apache-2.0 OR MIT | Linux |
| gobject-sys | 0.22.9 | MIT | Linux |
| graphene-rs | 0.22.8 | MIT | Linux |
| graphene-sys | 0.22.9 | MIT | Linux |
| gsk4 | 0.11.5 | MIT | Linux |
| gsk4-sys | 0.11.5 | MIT | Linux |
| gtk4 | 0.11.5 | MIT | Linux |
| gtk4-sys | 0.11.5 | MIT | Linux |
| harfrust | 0.5.2 | MIT | both |
| hashbrown | 0.15.5 | MIT OR Apache-2.0 | Linux |
| hashbrown | 0.17.2 | MIT OR Apache-2.0 | both |
| hex | 0.4.3 | MIT OR Apache-2.0 | Linux |
| hkdf | 0.13.0 | MIT OR Apache-2.0 | Linux |
| hmac | 0.13.0 | MIT OR Apache-2.0 | Linux |
| http | 1.6.0 | MIT OR Apache-2.0 | both |
| http-body | 1.1.0 | MIT | both |
| http-body-util | 0.1.5 | MIT | both |
| httparse | 1.10.1 | MIT OR Apache-2.0 | both |
| hybrid-array | 0.4.16 | MIT OR Apache-2.0 | both |
| hyper | 1.13.1 | MIT | both |
| hyper-rustls | 0.27.11 | Apache-2.0 OR ISC OR MIT | both |
| hyper-util | 0.1.23 | MIT | both |
| icu_collections | 2.4.0 | Unicode-3.0 | both |
| icu_locale_core | 2.4.0 | Unicode-3.0 | both |
| icu_normalizer | 2.4.0 | Unicode-3.0 | both |
| icu_normalizer_data | 2.4.0 | Unicode-3.0 | both |
| icu_properties | 2.4.0 | Unicode-3.0 | both |
| icu_properties_data | 2.4.0 | Unicode-3.0 | both |
| icu_provider | 2.4.0 | Unicode-3.0 | both |
| idna | 1.1.0 | MIT OR Apache-2.0 | both |
| idna_adapter | 1.2.2 | Apache-2.0 OR MIT | both |
| image | 0.25.10 | MIT OR Apache-2.0 | both |
| image-webp | 0.2.5 | MIT OR Apache-2.0 | both |
| indexmap | 2.15.0 | Apache-2.0 OR MIT | Linux |
| inout | 0.2.6 | MIT OR Apache-2.0 | Linux |
| ipnet | 2.12.3 | MIT OR Apache-2.0 | both |
| itoa | 1.0.19 | MIT OR Apache-2.0 | both |
| keyboard-types | 0.8.3 | MIT OR Apache-2.0 | Linux |
| keyring | 4.2.0 | MIT OR Apache-2.0 | both |
| keyring-core | 1.1.1 | MIT OR Apache-2.0 | both |
| ksni | 0.4.0 | Unlicense | Linux |
| kurbo | 0.13.2 | Apache-2.0 OR MIT | both |
| libadwaita | 0.9.2 | MIT | Linux |
| libadwaita-sys | 0.9.2 | MIT | Linux |
| libc | 0.2.192 | MIT OR Apache-2.0 | both |
| libm | 0.2.16 | MIT | both |
| libspa | 0.10.1 | MIT | Linux |
| libspa-sys | 0.10.1 | MIT | Linux |
| linebender_resource_handle | 0.1.1 | Apache-2.0 OR MIT | both |
| linux-raw-sys | 0.12.1 | Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT | Linux |
| litemap | 0.8.3 | Unicode-3.0 | both |
| lock_api | 0.4.14 | MIT OR Apache-2.0 | Linux |
| log | 0.4.35 | MIT OR Apache-2.0 | both |
| lru | 0.18.5 | MIT | both |
| memchr | 2.8.4 | Unlicense OR MIT | both |
| memmap2 | 0.9.12 | MIT OR Apache-2.0 | both |
| memoffset | 0.9.1 | MIT | Linux |
| miniz_oxide | 0.8.9 | MIT OR Zlib OR Apache-2.0 | both |
| miniz_oxide | 0.9.1 | MIT OR Zlib OR Apache-2.0 | both |
| mio | 1.2.6 | MIT | both |
| moxcms | 0.8.2 | BSD-3-Clause OR Apache-2.0 | both |
| mp4 | 0.14.0 | MIT | both |
| muxide | 0.5.0 | MIT OR Apache-2.0 | both |
| nom | 8.0.0 | MIT | Linux |
| num | 0.4.3 | MIT OR Apache-2.0 | Linux |
| num-bigint | 0.4.8 | MIT OR Apache-2.0 | both |
| num-complex | 0.4.6 | MIT OR Apache-2.0 | Linux |
| num-conv | 0.2.2 | MIT OR Apache-2.0 | both |
| num-integer | 0.1.47 | MIT OR Apache-2.0 | both |
| num-iter | 0.1.46 | MIT OR Apache-2.0 | Linux |
| num-rational | 0.4.2 | MIT OR Apache-2.0 | both |
| num-traits | 0.2.19 | MIT OR Apache-2.0 | both |
| num_threads | 0.1.8 | MIT OR Apache-2.0 | Linux |
| once_cell | 1.21.4 | MIT OR Apache-2.0 | both |
| openh264 | 0.9.10 | BSD-2-Clause | both |
| openh264-sys2 | 0.9.10 | BSD-2-Clause | both |
| openssl-probe | 0.2.2 | MIT OR Apache-2.0 | Linux |
| option-ext | 0.2.0 | MPL-2.0 | both |
| ordered-stream | 0.2.1 | MIT OR Apache-2.0 | Linux |
| os_pipe | 1.2.4 | MIT | Linux |
| pango | 0.22.9 | MIT | Linux |
| pango-sys | 0.22.11 | MIT | Linux |
| parking | 2.2.1 | Apache-2.0 OR MIT | Linux |
| parking_lot | 0.12.5 | MIT OR Apache-2.0 | Linux |
| parking_lot_core | 0.9.12 | MIT OR Apache-2.0 | Linux |
| percent-encoding | 2.3.2 | MIT OR Apache-2.0 | both |
| petgraph | 0.8.3 | MIT OR Apache-2.0 | Linux |
| pin-project-lite | 0.2.19 | Apache-2.0 OR MIT | both |
| piper | 0.2.5 | MIT OR Apache-2.0 | Linux |
| pipewire | 0.10.1 | MIT | Linux |
| pipewire-sys | 0.10.1 | MIT | Linux |
| png | 0.18.1 | MIT OR Apache-2.0 | both |
| polling | 3.12.0 | Apache-2.0 OR MIT | Linux |
| pollster | 1.0.3 | MIT OR Apache-2.0 | Linux |
| polycool | 0.4.0 | MIT OR Apache-2.0 | both |
| potential_utf | 0.1.6 | Unicode-3.0 | both |
| powerfmt | 0.2.1 | MIT OR Apache-2.0 | both |
| ppv-lite86 | 0.2.21 | MIT OR Apache-2.0 | both |
| proc-macro2 | 1.0.113 | MIT OR Apache-2.0 | Linux |
| pxfm | 0.2.5 | BSD-3-Clause OR Apache-2.0 | both |
| quick-error | 2.0.1 | MIT OR Apache-2.0 | both |
| quote | 1.0.47 | MIT OR Apache-2.0 | Linux |
| rand_chacha | 0.10.1 | MIT OR Apache-2.0 | both |
| rand_core | 0.10.1 | MIT OR Apache-2.0 | both |
| rangemap | 1.10.0 | MIT OR Apache-2.0 | both |
| read-fonts | 0.37.0 | MIT OR Apache-2.0 | both |
| read-fonts | 0.47.0 | MIT OR Apache-2.0 | both |
| regex | 1.13.2 | MIT OR Apache-2.0 | Windows |
| regex-automata | 0.4.19 | MIT OR Apache-2.0 | Windows |
| regex-syntax | 0.8.12 | MIT OR Apache-2.0 | Windows |
| reqwest | 0.13.6 | MIT OR Apache-2.0 | both |
| rqrr | 0.11.0 | (MIT OR Apache-2.0) AND ISC | both |
| rustc-hash | 2.1.5 | Apache-2.0 OR MIT | both |
| rustix | 1.1.7 | Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT | Linux |
| rustls | 0.23.49 | Apache-2.0 OR ISC OR MIT | both |
| rustls-native-certs | 0.8.5 | Apache-2.0 OR ISC OR MIT | Linux |
| rustls-pki-types | 1.16.0 | MIT OR Apache-2.0 | both |
| rustls-platform-verifier | 0.7.1 | MIT OR Apache-2.0 | both |
| rustls-webpki | 0.103.17 | ISC | both |
| ryu | 1.0.23 | Apache-2.0 OR BSL-1.0 | both |
| scopeguard | 1.2.0 | MIT OR Apache-2.0 | both |
| secret-service | 5.2.0 | MIT OR Apache-2.0 | Linux |
| self_cell | 1.3.0 | Apache-2.0 OR GPL-2.0-only | both |
| serde | 1.0.230 | MIT OR Apache-2.0 | both |
| serde_core | 1.0.230 | MIT OR Apache-2.0 | both |
| serde_json | 1.0.158 | MIT OR Apache-2.0 | both |
| serde_urlencoded | 0.7.1 | MIT OR Apache-2.0 | both |
| sha2 | 0.11.3 | MIT OR Apache-2.0 | both |
| signal-hook-registry | 1.4.9 | MIT OR Apache-2.0 | Linux |
| simd-adler32 | 0.3.10 | MIT | both |
| skrifa | 0.40.0 | MIT OR Apache-2.0 | both |
| skrifa | 0.50.0 | MIT OR Apache-2.0 | both |
| slab | 0.4.12 | MIT | both |
| slotmap | 1.1.1 | Zlib | both |
| smallvec | 1.16.7 | MIT OR Apache-2.0 | both |
| smol_str | 0.3.7 | MIT OR Apache-2.0 | both |
| socket2 | 0.6.7 | MIT OR Apache-2.0 | both |
| stable_deref_trait | 1.2.1 | MIT OR Apache-2.0 | both |
| strict-num | 0.1.1 | MIT | both |
| subtle | 2.6.1 | BSD-3-Clause | both |
| swash | 0.2.11 | Apache-2.0 OR MIT | both |
| syn | 3.0.14 | MIT OR Apache-2.0 | Linux |
| sync_wrapper | 1.0.3 | Apache-2.0 | both |
| sys-locale | 0.3.2 | MIT OR Apache-2.0 | both |
| thiserror | 1.0.69 | MIT OR Apache-2.0 | both |
| thiserror | 2.0.28 | MIT OR Apache-2.0 | both |
| time | 0.3.55 | MIT OR Apache-2.0 | both |
| time-core | 0.1.9 | MIT OR Apache-2.0 | both |
| tiny-skia | 0.12.0 | BSD-3-Clause | both |
| tiny-skia-path | 0.12.0 | BSD-3-Clause | both |
| tinystr | 0.8.5 | Unicode-3.0 | both |
| tinyvec | 1.13.3 | Zlib OR Apache-2.0 OR MIT | both |
| tokio | 1.55.1 | MIT | both |
| tokio-rustls | 0.26.6 | MIT OR Apache-2.0 | both |
| tower | 0.5.3 | MIT | both |
| tower-http | 0.7.1 | MIT | both |
| tower-layer | 0.3.3 | MIT | both |
| tower-service | 0.3.3 | MIT | both |
| tracing | 0.1.45 | MIT | both |
| tracing-core | 0.1.37 | MIT | both |
| tree_magic_mini | 3.2.2 | MIT | Linux |
| try-lock | 0.2.5 | MIT | both |
| ttf-parser | 0.25.1 | MIT OR Apache-2.0 | both |
| typenum | 1.20.1 | MIT OR Apache-2.0 | both |
| unicode-bidi | 0.3.18 | MIT OR Apache-2.0 | both |
| unicode-ident | 1.0.27 | (MIT OR Apache-2.0) AND Unicode-3.0 | Linux |
| unicode-linebreak | 0.1.5 | Apache-2.0 | both |
| unicode-script | 0.5.9 | MIT OR Apache-2.0 | both |
| unicode-segmentation | 1.14.0 | MIT OR Apache-2.0 | both |
| untrusted | 0.9.0 | ISC | both |
| url | 2.5.9 | MIT OR Apache-2.0 | both |
| utf8_iter | 1.1.0 | Apache-2.0 OR MIT | both |
| utf_types | 1.0.0 | Apache-2.0 OR MIT | both |
| uuid | 1.30.1 | Apache-2.0 OR MIT | Linux |
| want | 0.3.2 | MIT | both |
| wayland-backend | 0.3.17 | MIT | Linux |
| wayland-client | 0.31.15 | MIT | Linux |
| wayland-protocols | 0.32.13 | MIT | Linux |
| wayland-protocols-wlr | 0.3.12 | MIT | Linux |
| wayland-sys | 0.31.11 | MIT | Linux |
| weezl | 0.1.12 | MIT OR Apache-2.0 | both |
| wide | 1.8.0 | Zlib OR Apache-2.0 OR MIT | both |
| widestring | 1.2.1 | MIT OR Apache-2.0 | Windows |
| windows | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows | 0.48.0 | MIT OR Apache-2.0 | Windows |
| windows | 0.61.3 | MIT OR Apache-2.0 | Windows |
| windows | 0.62.2 | MIT OR Apache-2.0 | Windows |
| windows-collections | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-collections | 0.2.0 | MIT OR Apache-2.0 | Windows |
| windows-collections | 0.3.2 | MIT OR Apache-2.0 | Windows |
| windows-core | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-core | 0.61.2 | MIT OR Apache-2.0 | Windows |
| windows-core | 0.62.2 | MIT OR Apache-2.0 | Windows |
| windows-future | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-future | 0.2.1 | MIT OR Apache-2.0 | Windows |
| windows-future | 0.3.2 | MIT OR Apache-2.0 | Windows |
| windows-link | 0.1.3 | MIT OR Apache-2.0 | Windows |
| windows-link | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-link | 0.2.1 | MIT OR Apache-2.0 | Windows |
| windows-native-keyring-store | 1.1.0 | MIT OR Apache-2.0 | Windows |
| windows-numerics | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-numerics | 0.2.0 | MIT OR Apache-2.0 | Windows |
| windows-numerics | 0.3.1 | MIT OR Apache-2.0 | Windows |
| windows-reference | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-registry | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-result | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-result | 0.3.4 | MIT OR Apache-2.0 | Windows |
| windows-result | 0.4.1 | MIT OR Apache-2.0 | Windows |
| windows-strings | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-strings | 0.4.2 | MIT OR Apache-2.0 | Windows |
| windows-strings | 0.5.1 | MIT OR Apache-2.0 | Windows |
| windows-sys | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-sys | 0.61.2 | MIT OR Apache-2.0 | Windows |
| windows-targets | 0.48.5 | MIT OR Apache-2.0 | Windows |
| windows-threading | 0.1.0 | MIT OR Apache-2.0 | Windows |
| windows-threading | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows-threading | 0.2.1 | MIT OR Apache-2.0 | Windows |
| windows-time | 0.101.0 | MIT OR Apache-2.0 | Windows |
| windows_x86_64_gnu | 0.48.5 | MIT OR Apache-2.0 | Windows |
| winnow | 1.0.5 | MIT | Linux |
| wl-clipboard-rs | 0.9.5 | MIT OR Apache-2.0 | Linux |
| writeable | 0.6.4 | Unicode-3.0 | both |
| x11 | 2.21.0 | MIT | Linux |
| x11rb | 0.13.2 | MIT OR Apache-2.0 | Linux |
| x11rb-protocol | 0.13.2 | MIT OR Apache-2.0 | Linux |
| xcap | 0.11.0 | Apache-2.0 | both |
| xcb | 1.7.1 | MIT | Linux |
| xkbcommon | 0.9.0 | MIT | Linux |
| xkeysym | 0.2.1 | MIT OR Apache-2.0 OR Zlib | Linux |
| yazi | 0.2.2 | Apache-2.0 OR MIT | both |
| yoke | 0.8.4 | Unicode-3.0 | both |
| zbus | 5.19.2 | MIT | Linux |
| zbus | 6.11.1 | MIT | Linux |
| zbus-secret-service-keyring-store | 1.0.1 | MIT OR Apache-2.0 | Linux |
| zbus_names | 4.3.5 | MIT | Linux |
| zbus_utils | 6.2.2 | MIT | Linux |
| zcheapstr | 1.4.0 | MIT | Linux |
| zeno | 0.3.3 | Apache-2.0 OR MIT | both |
| zerocopy | 0.8.66 | BSD-2-Clause OR Apache-2.0 OR MIT | both |
| zerofrom | 0.1.8 | Unicode-3.0 | both |
| zeroize | 1.9.2 | Apache-2.0 OR MIT | both |
| zerotrie | 0.2.5 | Unicode-3.0 | both |
| zerovec | 0.11.9 | Unicode-3.0 | both |
| zmij | 1.0.23 | MIT | both |
| zocket | 0.3.0 | MIT | Linux |
| zruntime | 0.3.1 | MIT | Linux |
| zune-core | 0.5.6 | MIT OR Apache-2.0 OR Zlib | both |
| zune-jpeg | 0.5.19 | MIT OR Apache-2.0 OR Zlib | both |
| zvariant | 5.15.2 | MIT | Linux |
| zvariant_utils | 4.2.1 | MIT | Linux |
