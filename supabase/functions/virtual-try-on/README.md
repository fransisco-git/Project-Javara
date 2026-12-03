# Supabase Edge Function: `virtual-try-on`

Proxy aman antara aplikasi Flutter **Javara** dan Genlook Virtual Try-On API (`https://api.genlook.app/tryon/v1`).

## 1. Login & Link ke Project Supabase (`elskuwdtxlhmyicwxskx`)
```powershell
cd "c:\Users\Lenovo\Documents\Mobile JAVARA\Javara"
npx supabase login
npx supabase link --project-ref elskuwdtxlhmyicwxskx
```

## 2. Set Secret & Deploy Edge Function
```powershell
npx supabase secrets set GENLOOK_API_KEY="YOUR_GENLOOK_API_KEY"
npx supabase functions deploy virtual-try-on --no-verify-jwt
```

## 3. Build APK Release Flutter
Project URL (`https://elskuwdtxlhmyicwxskx.supabase.co`) dan Publishable Key sudah terpasang sebagai default di `lib/core/config/app_config.dart` (dan tetap bisa di-override lewat `--dart-define`):
```powershell
flutter build apk --release
```
