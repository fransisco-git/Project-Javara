# Supabase Edge Function: `virtual-try-on`

Proxy aman antara aplikasi Flutter **Javara** dan Genlook Try-On API.

## 1. Set Secrets di Supabase
```bash
supabase secrets set GENLOOK_API_KEY="YOUR_GENLOOK_API_KEY"
# Opsional jika endpoint Genlook kustom:
# supabase secrets set GENLOOK_API_URL="https://api.genlook.app/v1/try-on"
```

## 2. Deploy Edge Function
```bash
supabase functions deploy virtual-try-on --no-verify-jwt
```

## 3. Build APK Release Flutter
```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<PROJECT_REF>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<YOUR_SUPABASE_ANON_KEY>
```

Opsional jika foto busana di-host di Supabase Storage public bucket:
```bash
--dart-define=GARMENT_ASSET_BASE_URL=https://<PROJECT_REF>.supabase.co/storage/v1/object/public/garments
```
