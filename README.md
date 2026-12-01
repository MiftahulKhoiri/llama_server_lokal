# Llama_server_lokal

Pasang dan jalankan **llama-server** (llama.cpp) di Raspberry Pi / Linux sebagai server AI
lokal yang:

- memakai **semua model GGUF dari satu folder** (mode router; model dipilih lewat API dan
  dimuat otomatis saat diminta),
- hanya bisa diakses dari **Pi itu sendiri dan perangkat di jaringan Tailscale**-mu
  (tidak terbuka ke WiFi/LAN, tidak ke internet),
- bisa jalan **otomatis** (service systemd, nyala saat boot) atau **manual**.

API-nya kompatibel OpenAI (`/v1/chat/completions`, `/v1/models`, dst.), jadi bisa dipakai
klien apa pun yang mendukung OpenAI API.

## Cara kerja

```
Termux / laptop ──Tailscale──▶ 100.x.x.x:8080 ──tailscale serve──▶ 127.0.0.1:8080
                                                                    llama-server (router)
                                                                     └─ ~/models/*.gguf
```

- llama-server hanya mendengar di `127.0.0.1`, jadi tertutup dari jaringan lain.
- `tailscale serve --tcp` meneruskan port yang sama di alamat Tailscale Pi ke server lokal
  (*tailnet only*, bukan Funnel). Lalu lintasnya terenkripsi WireGuard.
- `--models-max 1`: memuat model lain otomatis melepas model sebelumnya, supaya RAM aman.

## Instalasi

Butuh: Raspberry Pi OS / Debian / Ubuntu, `sudo`, dan Tailscale yang sudah login
(opsional, tanpa Tailscale server hanya bisa diakses dari Pi).

```bash
git clone https://github.com/MiftahulKhoiri/Llama_server_lokal.git
cd Llama_server_lokal
./install.sh
```

Pemasang akan:

1. memeriksa dependensi (`git cmake build-essential curl python3`), menawarkan `apt install` bila kurang;
2. memakai llama.cpp yang sudah ada (default `~/llama.cpp`) atau mengunduh & membangunnya
   (10–30 menit di Pi 5);
3. menanyakan **folder model** (default `~/models`) dan menampilkan model yang ditemukan,
   serta memakai file `*preset*.ini` di folder itu bila ada;
4. menanyakan **mode jalan**:
   - **1) Otomatis**: service systemd `llama-server`, langsung jalan dan nyala sendiri saat boot;
   - **2) Manual**: tidak jalan sendiri; jalankan dengan `llama-lokal start`;
5. menulis `config.env`, memasang perintah `llama-lokal` ke `~/.local/bin`;
6. memasang service (mode otomatis) atau mematikan service lama (mode manual);
7. meneruskan port ke Tailscale;
8. menguji `/health` dan menampilkan alamat akses.

Tanpa tanya-jawab:

```bash
./install.sh --auto -y          # otomatis, semua default
./install.sh --manual -y        # manual, semua default
./install.sh --models /data/gguf --port 8080 --auto
```

| Opsi | Arti |
|---|---|
| `--auto` / `--manual` | mode jalan |
| `--models DIR` | folder model GGUF |
| `--port N` | port (default 8080) |
| `--llama-dir DIR` | folder llama.cpp (default `~/llama.cpp`) |
| `--rebuild` | bangun ulang llama-server (tawarkan `git pull` dulu) |
| `--no-tailscale` | jangan teruskan ke Tailscale (hanya lokal) |
| `-y` | terima semua jawaban default |

Menjalankan `./install.sh` lagi aman: nilai lama di `config.env` jadi default, dan bisa
dipakai untuk **pindah mode** (otomatis ↔ manual).

> Jika sebelumnya sudah ada service `llama-server` yang bukan buatan repo ini, unitnya
> dicadangkan ke `backup/` sebelum diganti atau dimatikan.

## Pemakaian

```bash
llama-lokal status      # mode, proses, health, alamat akses
llama-lokal start       # jalankan (manual: di latar belakang; --fg: di depan layar)
llama-lokal stop
llama-lokal restart     # setelah mengubah config.env
llama-lokal logs        # ikuti log (journalctl di mode otomatis, logs/server.log di mode manual)
llama-lokal models      # daftar model + status loaded/unloaded
llama-lokal url         # alamat lokal & Tailscale
```

Di mode otomatis, `start/stop/restart` memakai `sudo systemctl`.

### Memanggil dari perangkat lain (lewat Tailscale)

```bash
curl http://<ip-tailscale-pi>:8080/v1/models

curl http://<ip-tailscale-pi>:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model": "Qwen3.5-4B-Instruct-Q4_K_M",
       "messages": [{"role": "user", "content": "Halo!"}]}'
```

Nama model = nama file GGUF tanpa `.gguf`. Web UI bawaan llama.cpp juga bisa dibuka di
browser: `http://<ip-tailscale-pi>:8080`.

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
| `HOST` | `127.0.0.1` | biarkan; akses jaringan lewat Tailscale |
| `PORT` | `8080` | port lokal dan Tailscale |
| `TAILSCALE` | `1` | teruskan port ke Tailscale |
| `CTX_SIZE` | kosong | panjang konteks (kosong = ikut preset/model) |
| `API_KEY` | kosong | jika diisi, klien wajib kirim `Authorization: Bearer <key>` |
| `EXTRA_ARGS` | kosong | argumen tambahan llama-server, mis. `--threads 4` |

Penjelasan lengkap ada di `config.env.example`. Setelah mengubah: `llama-lokal restart`.
Mengganti `MODE` atau `PORT` sebaiknya lewat `./install.sh` agar service & Tailscale ikut diperbarui.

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
- **Tidak bisa diakses dari HP**: pastikan HP login ke tailnet yang sama dan
  `tailscale serve status` menampilkan `tcp://…:8080 (tailnet only)`.
- **Model gagal dimuat / Pi lambat**: model terlalu besar untuk RAM; pakai kuantisasi
  lebih kecil atau kurangi konteks (`CTX_SIZE`).
- **Log**: `llama-lokal logs`.

## Lisensi

GPL-3.0 (lihat `LICENSE`).
