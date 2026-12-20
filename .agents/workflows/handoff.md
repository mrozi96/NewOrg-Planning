---
description: Simpan ringkasan progres sesi ke STATUS.md sebelum membuka percakapan baru.
---

# Session Handoff

Buat atau timpa file `STATUS.md` di *root* proyek berdasarkan pekerjaan yang sudah dilakukan pada percakapan ini.

## Aturan Hemat Token
- **Jangan memindai ulang repositori:** Gunakan hanya konteks dari percakapan saat ini.
- **Timpa konten lama:** Pertahankan hanya status terkini; hapus detail tugas lama yang sudah selesai dan tidak relevan lagi.
- **Maksimal 40 baris:** Tulis dalam poin-poin singkat tanpa narasi pembuka atau penutup.

## Format Wajib `STATUS.md`
```markdown
# Project Checkpoint
**Updated:** [YYYY-MM-DD HH:MM]

## Selesai (Sesi Terakhir)
- [Maksimal 3–5 poin perubahan utama yang sudah terverifikasi]

## File Terkait
- `path/to/file` — [peran atau perubahan singkat]

## Kendala / Catatan Teknis (Jika Ada)
- [Bug terbuka, keputusan arsitektur penting, atau konfigurasi yang perlu diingat]

## Langkah Berikutnya
1. [Satu target tugas spesifik berikutnya beserta nama file/fungsi terkait]
```
