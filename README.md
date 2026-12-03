# Llama_server_lokal

Pasang dan jalankan **llama-server** (llama.cpp) di Raspberry Pi / Linux sebagai server AI
lokal yang:

- memakai **semua model GGUF dari satu folder** (mode router; model dipilih lewat API dan
  dimuat otomatis saat diminta),
- bisa diakses dari **WiFi/LAN, Tailscale, dan Pi itu sendiri**, atau dibatasi hanya
  Tailscale + lokal, atau lokal saja (dipilih saat instal),
- bisa jalan **otomatis** (service systemd, nyala saat boot) atau **manual**.

API-nya kompatibel OpenAI (`/v1/chat/completions`, `/v1/models`, dst.), jadi bisa dipakai
klien apa pun yang mendukung OpenAI API.

## Pilihan akses

| Akses | Bisa dipakai dari | Cara kerja |
|---|---|---|
| **1) LAN + Tailscale + lokal** (default) | perangkat di WiFi/LAN yang sama, perangkat di tailnet, Pi sendiri | llama-server mendengar di `0.0.0.0`; alamat Tailscale Pi langsung bisa dipakai |
| **2) Tailscale + lokal** | perangkat di tailnet, Pi sendiri | llama-server hanya di `127.0.0.1`; `tailscale serve --tcp` meneruskan port yang sama di alamat Tailscale (*tailnet only*, bukan Funnel) |
| **3) Lokal saja** | Pi sendiri | llama-server hanya di `127.0.0.1` |

```
HP/laptop di WiFi yang sama ──▶ 192.168.x.x:8080 ─┐
HP/laptop di tailnet ─Tailscale─▶ 100.x.x.x:8080 ──┼─▶ llama-server (router, akses 1)
Pi sendiri ───────────────────▶ 127.0.0.1:8080 ───┘     └─ ~/models/*.gguf
```

- Akses LAN cocok untuk perangkat yang tidak bisa memasang Tailscale dan lebih cepat karena
  tidak lewat relay. Siapa pun di WiFi yang sama bisa memakainya, jadi isi `API_KEY` di
  `config.env` jika jaringannya tidak sepenuhnya milikmu.
- IP LAN bisa berubah (DHCP / hotspot HP). `llama-lokal url` selalu menampilkan IP terkini;
  di perangkat yang mendukung mDNS bisa juga memakai `http://raspberrypi.local:8080`.
- `--models-max 1`: memuat model lain otomatis melepas model sebelumnya, supaya RAM aman.

## Kontrol jarak jauh (untuk Coding_server di mesin lain)

Bila llama-server ini dipakai aplikasi di **mesin lain** — mis. Pi 5 khusus llama-server dan Coding_server di
Pi 3 — aplikasi itu tidak bisa menulis file preset di Pi ini. Service user **`llama-control`**
(`scripts/control-api.py`, hanya pustaka standar Python) menjembataninya:

```
Coding_server (Pi 3) ── PUT /preset + token ──▶ llama-control :8081 (Pi 5)
                                                 ├─ tulis MODELS_PRESET (~/models/coding_server_presets.ini)
                                                 └─ GET /models?reload=1 → llama-server membaca ulang, tanpa restart
```

- Diaktifkan saat `./install.sh` (pertanyaan **Kontrol jarak jauh**, atau `--control` / `--no-control`).
  Bila belum ada file preset, dibuat `$MODELS_DIR/coding_server_presets.ini`.
- Port `CONTROL_PORT` (bawaan port llama-server + 1 = **8081**), host sama dengan llama-server (`HOST`).
- Wajib token (`CONTROL_TOKEN`, dibuat otomatis). Lihat alamat & token: **`llama-lokal token`**, lalu isi di
  Coding_server: *AI Pengaturan → AI Agent → Konteks model → 🔗 Hubungkan*.
- Token hanya bisa mengubah **ukuran konteks** (kunci `c` / `ctx-size` di preset); kunci lain ditolak.
- Service user (tanpa sudo): `systemctl --user status llama-control`. Agar nyala saat boot tanpa login,
  installer menawarkan `sudo loginctl enable-linger $USER`.
- `CTX_SIZE` di `config.env` harus kosong: argumen `-c` mengalahkan preset (diagnosis tampil di Coding_server).

| Endpoint | Token | Fungsi |
|---|---|---|
| `GET /health` | – | `{"ok": true}` |
| `GET /preset` | ✔ | isi preset + diagnosis (router memakai preset? `-c` mengalahkan?) |
| `PUT /preset` `{"content": "…"}` | ✔ | tulis preset lalu router membaca ulang |

## Instalasi

Butuh: Raspberry Pi OS / Debian / Ubuntu dan `sudo`. Tailscale opsional (wajib untuk akses 2).

```bash
git clone https://github.com/MiftahulKhoiri/Llama_server_lokal.git
cd Llama_server_lokal
./install.sh
```

Pemasang akan:

1. memeriksa dependensi (`git cmake build-essential curl python3`), menawarkan `apt install` bila kurang;
2. memakai llama.cpp yang sudah ada (default `~/llama.cpp`) atau mengunduh & membangunnya
   (10–30 menit di Pi 5). Ini folder **program**, bukan folder model, cukup tekan Enter;
3. menanyakan **folder model** (default `~/models`) dan menampilkan model yang ditemukan,
   serta memakai file `*preset*.ini` di folder itu bila ada;
4. menanyakan **mode jalan**:
   - **1) Otomatis**: service systemd `llama-server`, langsung jalan dan nyala sendiri saat boot;
   - **2) Manual**: tidak jalan sendiri; jalankan dengan `llama-lokal start`;
5. menanyakan **port** dan **akses jaringan** (tabel di atas);
6. menulis `config.env`, memasang perintah `llama-lokal` ke `~/.local/bin`;
7. memasang service (mode otomatis) atau mematikan service lama (mode manual), dan
   menyalakan/mematikan penerusan `tailscale serve` sesuai akses;
8. menguji `/health` dan menampilkan semua alamat akses.

Path folder yang diketik relatif dianggap dari folder home dan disimpan sebagai path
lengkap; folder di dalam folder repo ditolak.

Tanpa tanya-jawab:

```bash
./install.sh --auto -y                       # otomatis, semua default (akses LAN)
./install.sh --auto --access tailscale -y    # otomatis, hanya Tailscale + lokal
./install.sh --manual -y                     # manual, semua default
./install.sh --models /data/gguf --port 8080 --auto
```

| Opsi | Arti |
|---|---|
| `--auto` / `--manual` | mode jalan |
| `--access lan\|tailscale\|lokal` | akses jaringan |
| `--models DIR` | folder model GGUF |
| `--port N` | port (default 8080) |
| `--llama-dir DIR` | folder llama.cpp (default `~/llama.cpp`) |
| `--rebuild` | bangun ulang llama-server (tawarkan `git pull` dulu) |
| `--no-tailscale` | sama dengan `--access lokal` |
| `-y` | terima semua jawaban default |

Menjalankan `./install.sh` lagi aman: nilai lama di `config.env` jadi default, dan bisa
dipakai untuk **pindah mode** (otomatis ↔ manual) atau **pindah akses**.

> Jika sebelumnya sudah ada service `llama-server` yang bukan buatan repo ini, unitnya
> dicadangkan ke `backup/` sebelum diganti atau dimatikan.

## Pemakaian

```bash
llama-lokal status      # mode, akses, proses, health, alamat akses
llama-lokal start       # jalankan (manual: di latar belakang; --fg: di depan layar)
llama-lokal stop
llama-lokal restart     # setelah mengubah config.env
llama-lokal logs        # ikuti log (journalctl di mode otomatis, logs/server.log di mode manual)
llama-lokal models      # daftar model + status loaded/unloaded
llama-lokal url         # alamat lokal, LAN, dan Tailscale
```

Di mode otomatis, `start/stop/restart` memakai `sudo systemctl`.

### Memanggil dari perangkat lain

Pakai alamat dari `llama-lokal url` (IP LAN atau IP/nama Tailscale):

```bash
curl http://<alamat-pi>:8080/v1/models

curl http://<alamat-pi>:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model": "Qwen3.5-4B-Instruct-Q4_K_M",
       "messages": [{"role": "user", "content": "Halo!"}]}'
```

Nama model = nama file GGUF tanpa `.gguf`. Jika `API_KEY` diisi, tambahkan
`-H 'Authorization: Bearer <key>'`. Web UI bawaan llama.cpp juga bisa dibuka di
browser: `http://<alamat-pi>:8080`.

### Menambah / menghapus model

Taruh atau hapus file `.gguf` di folder model, lalu `llama-lokal restart`. Untuk
mengunduh, simpan dulu sebagai `.part` lalu ganti nama setelah selesai, supaya server
tidak melihat file setengah jadi.

## Konfigurasi (`config.env`)

| Nilai | Default | Arti |
|---|---|---|
| `MODE` | `auto` | `auto` (systemd) atau `manual` |
| `LLAMA_DIR` | `~/llama.cpp` | folder llama.cpp |
| `MODELS_DIR` | `~/models` | folder model GGUF |
| `MODELS_PRESET` | kosong | file preset INI llama-server (mis. konteks per model) |
| `MODELS_MAX` | `1` | jumlah model yang boleh dimuat bersamaan |
| `MODELS_AUTOLOAD` | `1` | `0` = model harus dimuat manual lewat `POST /models/load` |
| `ACCESS` | `lan` | `lan`, `tailscale`, atau `lokal` |
| `HOST` | `0.0.0.0` | diatur installer sesuai `ACCESS` |
| `PORT` | `8080` | port lokal, LAN, dan Tailscale |
| `TAILSCALE` | `0` | `1` hanya untuk `ACCESS=tailscale` (penerusan `tailscale serve`) |
| `CTX_SIZE` | kosong | panjang konteks (kosong = ikut preset/model) |
| `API_KEY` | kosong | jika diisi, klien wajib kirim `Authorization: Bearer <key>` |
| `EXTRA_ARGS` | kosong | argumen tambahan llama-server, mis. `--threads 4` |

Penjelasan lengkap ada di `config.env.example`. Setelah mengubah: `llama-lokal restart`.
Mengganti `MODE`, `ACCESS`, atau `PORT` lewat `./install.sh` agar service & Tailscale ikut diperbarui.

## Copot

```bash
./uninstall.sh
```

Menghentikan server, menghapus service buatan repo ini (dan menawarkan memulihkan unit lama
dari `backup/`), mematikan penerusan Tailscale, dan menghapus perintah `llama-lokal`.
Model, llama.cpp, dan `config.env` tidak disentuh.

## Struktur

```
install.sh                         pemasang interaktif / --auto / --manual
uninstall.sh                       pelepas
bin/llama-lokal                    perintah kendali (start/stop/status/...)
scripts/run-server.sh              menjalankan llama-server sesuai config.env (dipakai systemd & manual)
systemd/llama-server.service.template
config.env.example                 contoh & penjelasan konfigurasi
```

`config.env`, `logs/`, `run/`, `backup/`, dan `*.gguf` tidak ikut git.

## Pemecahan masalah

- **`Port 8080 sudah dipakai`** (mode manual): service lama masih jalan. Cek dengan
  `ss -ltnp 'sport = :8080'`, atau jalankan ulang `./install.sh --manual`.
- **Server gagal start setelah pindah ke akses LAN** (`address already in use`): penerusan
  `tailscale serve` lama masih memegang port. Matikan: `tailscale serve --tcp=8080 off`,
  lalu `llama-lokal restart`. (`install.sh` melakukan ini otomatis.)
- **Tidak bisa diakses lewat IP LAN**: pastikan `llama-lokal status` menampilkan akses `lan`,
  perangkat ada di WiFi yang sama, dan IP-nya masih sama (`llama-lokal url`).
- **Tidak bisa diakses dari HP lewat Tailscale**: pastikan HP login ke tailnet yang sama.
  Untuk akses 2, `tailscale serve status` harus menampilkan `tcp://…:8080 (tailnet only)`.
- **Model gagal dimuat / Pi lambat**: model terlalu besar untuk RAM; pakai kuantisasi
  lebih kecil atau kurangi konteks (`CTX_SIZE`).
- **Log**: `llama-lokal logs`.

## Lisensi

GPL-3.0 (lihat `LICENSE`).
