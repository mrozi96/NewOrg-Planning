---
description: Pulihkan konteks terakhir dari STATUS.md di awal percakapan baru.
---

# Resume Session

Pulihkan konteks kerja proyek secara minimal tanpa memindai seluruh direktori.

## Langkah Eksekusi
1. Baca file `STATUS.md` di *root* proyek. (Jika tidak ditemukan, cek `git log -n 3 --stat` via terminal).
2. **Jangan membaca file kode lain** sebelum mengetahui tugas yang diminta pengguna.
3. Jika pengguna menyertakan instruksi tambahan setelah perintah `/resume`, langsung eksekusi instruksi tersebut dengan mengacu pada konteks `STATUS.md`.
4. Jika pengguna hanya mengetik `/resume` tanpa instruksi tambahan, tampilkan ringkasan maksimal 3 baris berisi status terakhir dan tanyakan konfirmasi untuk langsung mengerjakan poin pada bagian **Langkah Berikutnya**.
