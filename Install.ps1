param(
    [switch]$WithRussian,
    [switch]$NoGui,
    [switch]$SkipConflictScan,
    [ValidateSet('gui', 'install', 'restore', 'status')][string]$Action = 'gui',
    [string]$AppPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, PresentationFramework, PresentationCore, WindowsBase

Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms, PresentationCore, WindowsBase -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

public class Win32WindowOwner : System.Windows.Forms.IWin32Window {
    private readonly IntPtr _hwnd;
    public Win32WindowOwner(IntPtr hwnd) { _hwnd = hwnd; }
    public IntPtr Handle { get { return _hwnd; } }
}

public static class RegionPatch {
    public static int Apply(byte[] data) {
        byte[] source = System.Text.Encoding.ASCII.GetBytes("ineligible");
        byte[] target = System.Text.Encoding.ASCII.GetBytes("inexigible");
        int count = 0;
        for (int i = 0; i <= data.Length - source.Length; i++) {
            if (data[i] != source[0]) continue;
            int j = 1;
            while (j < source.Length && data[i + j] == source[j]) j++;
            if (j != source.Length) continue;
            Buffer.BlockCopy(target, 0, data, i, target.Length);
            count++;
            i += source.Length - 1;
        }
        return count;
    }
}

public static class LiquidGlassRenderer {
    private static double Clamp01(double v) { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v); }
    private static double SmoothStep(double e0, double e1, double x) {
        double t = Clamp01((x - e0) / (e1 - e0));
        return t * t * (3.0 - 2.0 * t);
    }

    // Continuous-curvature squircle-blended rounded box SDF (Apple iOS 26/27 corner geometry)
    private static double SdSquircleBox(double px, double py, double cx, double cy, double hw, double hh, double r) {
        double ax = Math.Abs(px - cx);
        double ay = Math.Abs(py - cy);
        double ix = hw - r;
        double iy = hh - r;
        double qx = ax - ix;
        double qy = ay - iy;
        if (qx > 0.0 && qy > 0.0) {
            double circ = Math.Sqrt(qx * qx + qy * qy) - r;
            double sx = Math.Pow(qx / r, 3.6);
            double sy = Math.Pow(qy / r, 3.6);
            double sq = Math.Pow(sx + sy, 1.0 / 3.6) * r - r;
            return circ * 0.55 + sq * 0.45;
        }
        double edge = qx > qy ? qx : qy;
        return edge - r;
    }

    private static void SquircleNormal(double px, double py, double cx, double cy, double hw, double hh, double r, out double nx, out double ny) {
        const double eps = 0.70;
        double dx = SdSquircleBox(px + eps, py, cx, cy, hw, hh, r) - SdSquircleBox(px - eps, py, cx, cy, hw, hh, r);
        double dy = SdSquircleBox(px, py + eps, cx, cy, hw, hh, r) - SdSquircleBox(px, py - eps, cx, cy, hw, hh, r);
        double len = Math.Sqrt(dx * dx + dy * dy);
        if (len < 1e-6) { nx = 0.0; ny = -1.0; return; }
        nx = dx / len;
        ny = dy / len;
    }

    private static void BoxBlurH(float[] src, float[] dst, int w, int h, int radius) {
        double inv = 1.0 / (radius + radius + 1);
        for (int y = 0; y < h; y++) {
            int row = y * w * 3;
            double sr = 0, sg = 0, sb = 0;
            for (int i = -radius; i <= radius; i++) {
                int cx = i < 0 ? 0 : (i >= w ? w - 1 : i);
                int idx = row + cx * 3;
                sr += src[idx]; sg += src[idx + 1]; sb += src[idx + 2];
            }
            for (int x = 0; x < w; x++) {
                int o = row + x * 3;
                dst[o] = (float)(sr * inv);
                dst[o + 1] = (float)(sg * inv);
                dst[o + 2] = (float)(sb * inv);
                int xAdd = x + radius + 1; if (xAdd >= w) xAdd = w - 1;
                int xSub = x - radius; if (xSub < 0) xSub = 0;
                int iAdd = row + xAdd * 3;
                int iSub = row + xSub * 3;
                sr += src[iAdd] - src[iSub];
                sg += src[iAdd + 1] - src[iSub + 1];
                sb += src[iAdd + 2] - src[iSub + 2];
            }
        }
    }

    private static void BoxBlurV(float[] src, float[] dst, int w, int h, int radius) {
        double inv = 1.0 / (radius + radius + 1);
        int stride = w * 3;
        for (int x = 0; x < w; x++) {
            int col = x * 3;
            double sr = 0, sg = 0, sb = 0;
            for (int i = -radius; i <= radius; i++) {
                int cy = i < 0 ? 0 : (i >= h ? h - 1 : i);
                int idx = cy * stride + col;
                sr += src[idx]; sg += src[idx + 1]; sb += src[idx + 2];
            }
            for (int y = 0; y < h; y++) {
                int o = y * stride + col;
                dst[o] = (float)(sr * inv);
                dst[o + 1] = (float)(sg * inv);
                dst[o + 2] = (float)(sb * inv);
                int yAdd = y + radius + 1; if (yAdd >= h) yAdd = h - 1;
                int ySub = y - radius; if (ySub < 0) ySub = 0;
                int iAdd = yAdd * stride + col;
                int iSub = ySub * stride + col;
                sr += src[iAdd] - src[iSub];
                sg += src[iAdd + 1] - src[iSub + 1];
                sb += src[iAdd + 2] - src[iSub + 2];
            }
        }
    }

    private static void SampleRgb(float[] buf, int w, int h, double x, double y, out double r, out double g, out double b) {
        if (x < 0) x = 0; if (x > w - 1.001) x = w - 1.001;
        if (y < 0) y = 0; if (y > h - 1.001) y = h - 1.001;
        int x0 = (int)x; int y0 = (int)y;
        int x1 = x0 + 1; int y1 = y0 + 1;
        double fx = x - x0; double fy = y - y0;
        int i00 = (y0 * w + x0) * 3;
        int i10 = (y0 * w + x1) * 3;
        int i01 = (y1 * w + x0) * 3;
        int i11 = (y1 * w + x1) * 3;
        double w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy), w01 = (1 - fx) * fy, w11 = fx * fy;
        r = buf[i00] * w00 + buf[i10] * w10 + buf[i01] * w01 + buf[i11] * w11;
        g = buf[i00 + 1] * w00 + buf[i10 + 1] * w10 + buf[i01 + 1] * w01 + buf[i11 + 1] * w11;
        b = buf[i00 + 2] * w00 + buf[i10 + 2] * w10 + buf[i01 + 2] * w01 + buf[i11 + 2] * w11;
    }

    public static float[] BuildWallpaper(int w, int h, string kitRoot) {
        string[] candidates = new string[] {
            Path.Combine(kitRoot, "oled-planet.jpg"),
            Path.Combine(kitRoot, "..\\assets\\oled-planet.jpg")
        };
        foreach (string p in candidates) {
            if (!File.Exists(p)) continue;
            try {
                using (var src = new Bitmap(p))
                using (var dst = new Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format24bppRgb)) {
                    using (var g = Graphics.FromImage(dst)) {
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.SmoothingMode = SmoothingMode.HighQuality;
                        double scale = Math.Max((double)w / src.Width, (double)h / src.Height);
                        float dw = (float)(src.Width * scale);
                        float dh = (float)(src.Height * scale);
                        float dx = (w - dw) * 0.5f;
                        float dy = (h - dh) * 0.5f;
                        g.Clear(System.Drawing.Color.Black);
                        g.DrawImage(src, dx, dy, dw, dh);
                    }
                    var rect = new Rectangle(0, 0, w, h);
                    BitmapData bd = dst.LockBits(rect, ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format24bppRgb);
                    try {
                        int stride = bd.Stride;
                        byte[] raw = new byte[stride * h];
                        Marshal.Copy(bd.Scan0, raw, 0, raw.Length);
                        float[] bg = new float[w * h * 3];
                        for (int y = 0; y < h; y++) {
                            int rOff = y * stride;
                            int dOff = y * w * 3;
                            for (int x = 0; x < w; x++) {
                                byte b = raw[rOff + x * 3];
                                byte gr = raw[rOff + x * 3 + 1];
                                byte r = raw[rOff + x * 3 + 2];
                                // Pure OLED black crush for near-black pixels
                                if (r <= 4 && gr <= 4 && b <= 5) { r = 0; gr = 0; b = 0; }
                                bg[dOff + x * 3] = r;
                                bg[dOff + x * 3 + 1] = gr;
                                bg[dOff + x * 3 + 2] = b;
                            }
                        }
                        return bg;
                    } finally {
                        dst.UnlockBits(bd);
                    }
                }
            } catch {}
        }

        // Fallback procedural OLED #000000 + classic blue Earth horizon limb
        float[] fb = new float[w * h * 3];
        for (int y = 0; y < h; y++) {
            double v = (double)y / h;
            for (int x = 0; x < w; x++) {
                double u = (double)x / w;
                double dx = u - 0.92;
                double dy = v - 0.98;
                double rad = Math.Sqrt(dx * dx + dy * dy);
                double r = 0.0, g = 0.0, b = 0.0;
                if (rad < 0.78) {
                    double t = (0.78 - rad) / 0.78;
                    r = 8.0 + 48.0 * t;
                    g = 52.0 + 130.0 * t;
                    b = 148.0 + 107.0 * t;
                }
                double atmo = Math.Exp(-Math.Abs(rad - 0.78) * 32.0);
                r += 24.0 * atmo; g += 195.0 * atmo; b += 255.0 * atmo;
                int idx = (y * w + x) * 3;
                fb[idx] = (float)(r > 255.0 ? 255.0 : r);
                fb[idx + 1] = (float)(g > 255.0 ? 255.0 : g);
                fb[idx + 2] = (float)(b > 255.0 ? 255.0 : b);
            }
        }
        return fb;
    }

    public static float[] MicroBlurWallpaper(float[] bg, int w, int h, int radius) {
        float[] a = (float[])bg.Clone();
        float[] b = new float[bg.Length];
        for (int pass = 0; pass < 2; pass++) {
            BoxBlurH(a, b, w, h, radius);
            BoxBlurV(b, a, w, h, radius);
        }
        return a;
    }

    // Crystal-clear iOS 26/27 Liquid Glass shader: ZERO dark mud, sharp Snell meniscus refraction, true RGB dispersion, razor-sharp 1px Fresnel rim
    private static void RenderGlassPixel(float[] rawBg, float[] microBg, int pw, int ph, double x, double y,
        double d, double nx, double ny, double vy, double scale,
        double bevel, double refract, double chroma,
        double tintR, double tintG, double tintB, double tintAlpha,
        double specBoost, double minCrisp, out double rOut, out double gOut, out double bOut) {

        double edge = Clamp01(1.0 + d / bevel);
        double slope = Math.Pow(edge, 2.25);
        double disp = refract * slope;
        double chEdge = edge > 0.30 ? Math.Pow((edge - 0.30) / 0.70, 1.45) : 0.0;
        double ch = chroma * chEdge;

        double sx = x - nx * disp;
        double sy = y - ny * disp;
        double dummy1, dummy2;

        // Sharp unblurred background in edge meniscus; crisp micro-clarity or frosted interior
        double rRaw, gRaw, bRaw;
        SampleRgb(rawBg, pw, ph, sx - nx * ch, sy - ny * ch, out rRaw, out dummy1, out dummy2);
        SampleRgb(rawBg, pw, ph, sx, sy, out dummy1, out gRaw, out dummy2);
        SampleRgb(rawBg, pw, ph, sx + nx * ch, sy + ny * ch, out dummy1, out dummy2, out bRaw);

        double rMicro, gMicro, bMicro;
        SampleRgb(microBg, pw, ph, sx - nx * ch * 0.5, sy - ny * ch * 0.5, out rMicro, out dummy1, out dummy2);
        SampleRgb(microBg, pw, ph, sx, sy, out dummy1, out gMicro, out dummy2);
        SampleRgb(microBg, pw, ph, sx + nx * ch * 0.5, sy + ny * ch * 0.5, out dummy1, out dummy2, out bMicro);

        double crispWeight = minCrisp + (1.0 - minCrisp) * slope;
        double rr = rMicro * (1.0 - crispWeight) + rRaw * crispWeight;
        double gg = gMicro * (1.0 - crispWeight) + gRaw * crispWeight;
        double bb = bMicro * (1.0 - crispWeight) + bRaw * crispWeight;

        // Clean optical saturation boost without muting or darkening colors
        double lum = 0.2126 * rr + 0.7152 * gg + 0.0722 * bb;
        double sat = 1.16;
        rr = lum + (rr - lum) * sat;
        gg = lum + (gg - lum) * sat;
        bb = lum + (bb - lum) * sat;

        // Pure clear optical tint (air-glass Fresnel reflection or Apple sapphire glass tint)
        double gr = rr * (1.0 - tintAlpha) + tintR * tintAlpha;
        double gg2 = gg * (1.0 - tintAlpha) + tintG * tintAlpha;
        double gb = bb * (1.0 - tintAlpha) + tintB * tintAlpha;

        // Ultra-subtle top meniscus reflection (no milky haze across body)
        double dome = Math.Exp(-vy * 6.5) * (0.045 + 0.045 * specBoost);
        gr += (255.0 - gr) * dome;
        gg2 += (255.0 - gg2) * dome;
        gb += (255.0 - gb) * dome;

        // Razor-sharp 1px iOS 26/27 Fresnel specular rim (135° primary catchlight + 315° internal bounce)
        double dirSpec = Clamp01((-nx - ny) * 0.70710678);
        double bounceSpec = Clamp01((nx + ny) * 0.70710678);
        double rimLine = SmoothStep(-1.45 * scale, -0.15 * scale, d);
        double rimWeight = rimLine * (0.16 + (0.80 + 0.12 * specBoost) * Math.Pow(dirSpec, 1.45) + 0.48 * Math.Pow(bounceSpec, 1.75));
        if (rimWeight > 0.94) rimWeight = 0.94;

        gr = gr * (1.0 - rimWeight) + 255.0 * rimWeight;
        gg2 = gg2 * (1.0 - rimWeight) + 255.0 * rimWeight;
        gb = gb * (1.0 - rimWeight) + 255.0 * rimWeight;

        // Crisp subtle refractive dispersion glint strictly on the 1.8px outer edge
        double prismLine = SmoothStep(-2.6 * scale, -0.8 * scale, d) * (1.0 - SmoothStep(-0.7 * scale, 0.2 * scale, d));
        gr += prismLine * (Math.Max(0.0, -nx) * 26.0 + Math.Max(0.0, -ny) * 14.0);
        gb += prismLine * (Math.Max(0.0, nx) * 28.0 + Math.Max(0.0, ny) * 16.0);

        rOut = gr; gOut = gg2; bOut = gb;
    }

    public static BitmapSource RenderScene(int width, int height, double scale,
        float[] rawBg, float[] microBg,
        double winX, double winY, double winW, double winH, double winR,
        double cardX, double cardY, double cardW, double cardH, double cardR,
        double pathX, double pathY, double pathW, double pathH, double pathR,
        double statusX, double statusY, double statusW, double statusH, double statusR,
        double vpnX, double vpnY, double vpnW, double vpnH, double vpnR) {

        int pw = (int)Math.Round(width * scale);
        int ph = (int)Math.Round(height * scale);
        byte[] outBytes = new byte[pw * ph * 4];

        double wCx = (winX + winW * 0.5) * scale, wCy = (winY + winH * 0.5) * scale;
        double wHw = winW * 0.5 * scale, wHh = winH * 0.5 * scale, wRad = winR * scale;

        double cCx = (cardX + cardW * 0.5) * scale, cCy = (cardY + cardH * 0.5) * scale;
        double cHw = cardW * 0.5 * scale, cHh = cardH * 0.5 * scale, cRad = cardR * scale;

        double pCx = (pathX + pathW * 0.5) * scale, pCy = (pathY + pathH * 0.5) * scale;
        double pHw = pathW * 0.5 * scale, pHh = pathH * 0.5 * scale, pRad = pathR * scale;

        double sCx = (statusX + statusW * 0.5) * scale, sCy = (statusY + statusH * 0.5) * scale;
        double sHw = statusW * 0.5 * scale, sHh = statusH * 0.5 * scale, sRad = statusR * scale;

        double vCx = (vpnX + vpnW * 0.5) * scale, vCy = (vpnY + vpnH * 0.5) * scale;
        double vHw = vpnW * 0.5 * scale, vHh = vpnH * 0.5 * scale, vRad = vpnR * scale;

        double bevel = 15.0 * scale;
        double refract = 20.0 * scale;
        double chroma = 4.6 * scale;

        for (int y = 0; y < ph; y++) {
            for (int x = 0; x < pw; x++) {
                double dw = SdSquircleBox(x, y, wCx, wCy, wHw, wHh, wRad);
                int pIdx = (y * pw + x) * 4;
                if (dw > 16.0 * scale) {
                    outBytes[pIdx] = 0; outBytes[pIdx + 1] = 0; outBytes[pIdx + 2] = 0; outBytes[pIdx + 3] = 0;
                    continue;
                }
                if (dw > 0.5) {
                    double sh = Math.Exp(-dw / (5.2 * scale)) * 0.55;
                    outBytes[pIdx] = 0; outBytes[pIdx + 1] = 0; outBytes[pIdx + 2] = 0;
                    outBytes[pIdx + 3] = (byte)Math.Round(Clamp01(sh) * 255.0);
                    continue;
                }

                double winMask = Clamp01(0.5 - dw);
                int bIdx = (y * pw + x) * 3;
                double r = rawBg[bIdx];
                double g = rawBg[bIdx + 1];
                double b = rawBg[bIdx + 2];

                // Knife-sharp outer window glass bezel
                double winRim = SmoothStep(-1.3 * scale, 0.0, dw) * (1.0 - SmoothStep(-0.2 * scale, 0.5, dw));
                if (winRim > 0.0) {
                    double nx, ny;
                    SquircleNormal(x, y, wCx, wCy, wHw, wHh, wRad, out nx, out ny);
                    double spec = Math.Pow(Clamp01((-nx - ny) * 0.707 * 0.5 + 0.5), 1.6);
                    double rimAlpha = (0.14 + 0.34 * spec) * winRim;
                    r = r * (1.0 - rimAlpha) + 255.0 * rimAlpha;
                    g = g * (1.0 - rimAlpha) + 255.0 * rimAlpha;
                    b = b * (1.0 - rimAlpha) + 255.0 * rimAlpha;
                }

                // Main Crystal-Clear iOS 26/27 Liquid Glass Card (no dark mud!)
                double dc = SdSquircleBox(x, y, cCx, cCy, cHw, cHh, cRad);
                if (dc > 0.0 && dc < 11.0 * scale) {
                    double cardShadow = Math.Exp(-dc / (4.2 * scale)) * 0.35;
                    r *= (1.0 - cardShadow); g *= (1.0 - cardShadow); b *= (1.0 - cardShadow);
                }
                if (dc < 0.6) {
                    double cardMask = Clamp01(0.5 - dc);
                    double nx, ny;
                    SquircleNormal(x, y, cCx, cCy, cHw, cHh, cRad, out nx, out ny);
                    double vy = Clamp01((y - (cCy - cHh)) / (2.0 * cHh));
                    double gr, gg2, gb;
                    RenderGlassPixel(rawBg, microBg, pw, ph, x, y, dc, nx, ny, vy, scale,
                        bevel, refract, chroma, 240.0, 248.0, 255.0, 0.035, 0.0, 0.72,
                        out gr, out gg2, out gb);
                    r = r * (1.0 - cardMask) + gr * cardMask;
                    g = g * (1.0 - cardMask) + gg2 * cardMask;
                    b = b * (1.0 - cardMask) + gb * cardMask;
                }

                // Crystal-clear thin-walled Glass Capsules (path bar, status bar, VPN note)
                double dp = SdSquircleBox(x, y, pCx, pCy, pHw, pHh, pRad);
                double ds = SdSquircleBox(x, y, sCx, sCy, sHw, sHh, sRad);
                double dv = SdSquircleBox(x, y, vCx, vCy, vHw, vHh, vRad);
                double dIn = dp;
                double iCx = pCx, iCy = pCy, iHw = pHw, iHh = pHh, iRad = pRad;
                if (ds < dIn) { dIn = ds; iCx = sCx; iCy = sCy; iHw = sHw; iHh = sHh; iRad = sRad; }
                if (dv < dIn) { dIn = dv; iCx = vCx; iCy = vCy; iHw = vHw; iHh = vHh; iRad = vRad; }
                if (dIn < 0.6) {
                    double m = Clamp01(0.5 - dIn);
                    double nx, ny;
                    SquircleNormal(x, y, iCx, iCy, iHw, iHh, iRad, out nx, out ny);
                    double vyIn = Clamp01((y - (iCy - iHh)) / (2.0 * iHh));
                    double ir, ig, ib;
                    RenderGlassPixel(rawBg, microBg, pw, ph, x, y, dIn, nx, ny, vyIn, scale,
                        10.0 * scale, 12.0 * scale, 3.0 * scale, 242.0, 248.0, 255.0, 0.045, 0.15, 0.72,
                        out ir, out ig, out ib);
                    r = r * (1.0 - m) + ir * m;
                    g = g * (1.0 - m) + ig * m;
                    b = b * (1.0 - m) + ib * m;
                }

                int bi = (int)Math.Round(b); if (bi < 0) bi = 0; if (bi > 255) bi = 255;
                int gi = (int)Math.Round(g); if (gi < 0) gi = 0; if (gi > 255) gi = 255;
                int ri = (int)Math.Round(r); if (ri < 0) ri = 0; if (ri > 255) ri = 255;
                outBytes[pIdx] = (byte)bi;
                outBytes[pIdx + 1] = (byte)gi;
                outBytes[pIdx + 2] = (byte)ri;
                outBytes[pIdx + 3] = (byte)Math.Round(winMask * 255.0);
            }
        }

        var bmp = BitmapSource.Create(pw, ph, 96.0 * scale, 96.0 * scale, PixelFormats.Bgra32, null, outBytes, pw * 4);
        bmp.Freeze();
        return bmp;
    }

    public static BitmapSource RenderGlassPillAt(float[] rawBg, float[] microBg, int sceneW, int sceneH,
        double sceneX, double sceneY, int width, int height, double scale, int variant) {
        // variant: 0=pri norm, 1=pri hov, 2=pri press, 3=sec norm, 4=sec hov, 5=sec press, 6=mini norm, 7=mini hov, 8=mini press
        int pw = (int)Math.Round(width * scale);
        int ph = (int)Math.Round(height * scale);
        int sw = (int)Math.Round(sceneW * scale);
        int sh = (int)Math.Round(sceneH * scale);
        double offX = sceneX * scale;
        double offY = sceneY * scale;

        byte[] buf = new byte[pw * ph * 4];
        double cx = pw * 0.5, cy = ph * 0.5;
        double pad = 2.0 * scale;
        double hw = cx - pad, hh = cy - pad, rad = hh;
        bool primary = (variant <= 2);
        int state = variant % 3; // 0=normal, 1=hover, 2=pressed
        double bevel = Math.Min(13.0 * scale, hh * 0.58);

        double tR = primary ? 10.0 : 244.0;
        double tG = primary ? 132.0 : 249.0;
        double tB = 255.0;
        double tA = primary
            ? (state == 1 ? 0.42 : (state == 2 ? 0.24 : 0.30))
            : (state == 1 ? 0.14 : (state == 2 ? 0.02 : 0.055));
        double boost = state == 1 ? 0.90 : (state == 2 ? -0.10 : 0.30);

        for (int y = 0; y < ph; y++) {
            for (int x = 0; x < pw; x++) {
                double d = SdSquircleBox(x, y, cx, cy, hw, hh, rad);
                int idx = (y * pw + x) * 4;
                if (d > 2.5 * scale) {
                    buf[idx] = 0; buf[idx + 1] = 0; buf[idx + 2] = 0; buf[idx + 3] = 0;
                    continue;
                }
                if (d > 0.5) {
                    double shVal = Math.Exp(-d / (1.8 * scale)) * (primary ? 0.30 : 0.22);
                    buf[idx] = 0; buf[idx + 1] = 0; buf[idx + 2] = 0;
                    buf[idx + 3] = (byte)Math.Round(shVal * 255.0);
                    continue;
                }
                double mask = Clamp01(0.5 - d);
                double nx, ny;
                SquircleNormal(x, y, cx, cy, hw, hh, rad, out nx, out ny);
                double vy = Clamp01(y / (double)ph);

                double gr, gg2, gb;
                RenderGlassPixel(rawBg, microBg, sw, sh, offX + x, offY + y, d, nx, ny, vy, scale,
                    bevel, (primary ? 13.0 : 12.0) * scale, 4.5 * scale,
                    tR, tG, tB, tA, boost, 0.14, out gr, out gg2, out gb);

                int ri = (int)Math.Round(gr); if (ri < 0) ri = 0; if (ri > 255) ri = 255;
                int gi = (int)Math.Round(gg2); if (gi < 0) gi = 0; if (gi > 255) gi = 255;
                int bi = (int)Math.Round(gb); if (bi < 0) bi = 0; if (bi > 255) bi = 255;
                buf[idx] = (byte)bi;
                buf[idx + 1] = (byte)gi;
                buf[idx + 2] = (byte)ri;
                buf[idx + 3] = (byte)Math.Round(mask * 255.0);
            }
        }
        var bmp = BitmapSource.Create(pw, ph, 96.0 * scale, 96.0 * scale, PixelFormats.Bgra32, null, buf, pw * 4);
        bmp.Freeze();
        return bmp;
    }
}
'@

$manifestPath = Join-Path $PSScriptRoot 'release-manifest.json'
if (!(Test-Path -LiteralPath $manifestPath)) { $manifestPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'release-manifest.json' }
$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$script:ExpectedVersion = [string]$manifest.version
$script:ExpectedReplacements = [int]$manifest.region_replacements
$script:RegionBuilds = @($manifest.windows.x64, $manifest.windows.arm64)
$script:RegionOriginal = ''
$script:RegionPatched = ''
$script:AsarOriginal = [string]$manifest.app_asar_original_sha256
$script:AsarRussian = [string]$manifest.app_asar_russian_sha256
$script:AsarPrevRussian = @($manifest.app_asar_prev_russian_sha256 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$script:KnownRussianAsars = @($script:AsarRussian) + $script:AsarPrevRussian

function Get-FileSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try {
        ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLowerInvariant()
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
}

function Select-RegionBuild([string]$Server) {
    $hash = Get-FileSha256 $Server
    foreach ($build in $script:RegionBuilds) {
        if ($hash -in @($build.server_original_sha256, $build.server_patched_sha256)) {
            $script:RegionOriginal = $build.server_original_sha256
            $script:RegionPatched = $build.server_patched_sha256
            return
        }
    }
    throw "区域组件与已验证的 $($script:ExpectedVersion) 版本不一致。"
}

function Test-AntigravityDir([string]$Dir) {
    if ([string]::IsNullOrWhiteSpace($Dir)) { return $false }
    try {
        $resolved = [IO.Path]::GetFullPath($Dir.Trim()).TrimEnd('\')
        return ((Test-Path -LiteralPath (Join-Path $resolved 'Antigravity.exe')) -and
                (Test-Path -LiteralPath (Join-Path $resolved 'resources\bin\language_server.exe')) -and
                (Test-Path -LiteralPath (Join-Path $resolved 'resources\app.asar')))
    } catch {
        return $false
    }
}

function Resolve-AntigravityDirCandidate([string]$RawPath) {
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return '' }
    $clean = $RawPath.Trim()
    if ($clean.StartsWith('"')) {
        $endQ = $clean.IndexOf('"', 1)
        if ($endQ -gt 1) { $clean = $clean.Substring(1, $endQ - 1) }
    } elseif ($clean -match '^([^,]+\.(?:exe|cmd|bat))(?:\s|,|$)') {
        $clean = $Matches[1]
    }
    $clean = $clean.Trim('"', ' ')
    if ([string]::IsNullOrWhiteSpace($clean)) { return '' }
    try {
        if (Test-Path -LiteralPath $clean -PathType Leaf) { $clean = Split-Path -Parent $clean }
    } catch { return '' }

    $cur = $clean
    for ($depth = 0; $depth -lt 3 -and -not [string]::IsNullOrWhiteSpace($cur); $depth++) {
        if (Test-AntigravityDir $cur) { return ([IO.Path]::GetFullPath($cur).TrimEnd('\')) }
        $cur = Split-Path -Parent $cur
    }
    return ''
}

function Find-AntigravityLocation {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    $add = {
        param([string]$v)
        if (-not [string]::IsNullOrWhiteSpace($v) -and $seen.Add($v)) { [void]$candidates.Add($v) }
    }

    foreach ($p in @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity IDE'),
        (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Programs\Antigravity'),
        (Join-Path $env:ProgramFiles 'Antigravity'),
        (Join-Path ${env:ProgramFiles(x86)} 'Antigravity'),
        (Join-Path $env:ProgramW6432 'Antigravity'),
        'C:\Antigravity', 'D:\Antigravity', 'D:\Programs\Antigravity'
    )) { & $add $p }

    try {
        $procs = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
            Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe'" -ErrorAction SilentlyContinue
        } else {
            Get-WmiObject Win32_Process -Filter "Name='Antigravity.exe'" -ErrorAction SilentlyContinue
        }
        foreach ($proc in $procs) { & $add $proc.ExecutablePath }
    } catch {}

    foreach ($regRoot in @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )) {
        try {
            $entries = Get-ItemProperty -Path $regRoot -ErrorAction SilentlyContinue | Where-Object {
                $_.PSChildName -like '*Antigravity*' -or $_.DisplayName -like '*Antigravity*'
            }
            foreach ($entry in $entries) {
                foreach ($val in @($entry.InstallLocation, $entry.DisplayIcon, $entry.UninstallString)) { & $add $val }
            }
        } catch {}
    }

    foreach ($appKey in @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\Antigravity.exe',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\Antigravity.exe'
    )) {
        try {
            $ap = Get-ItemProperty -LiteralPath $appKey -ErrorAction SilentlyContinue
            if ($ap) { foreach ($val in @($ap.'(default)', $ap.Path)) { & $add $val } }
        } catch {}
    }

    foreach ($cmdName in @('Antigravity.exe', 'antigravity')) {
        try {
            $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cmd) { & $add $cmd.Source }
        } catch {}
    }

    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($lnkRoot in @(
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
            ([Environment]::GetFolderPath('Desktop')),
            ([Environment]::GetFolderPath('CommonDesktopDirectory'))
        )) {
            if ([string]::IsNullOrWhiteSpace($lnkRoot) -or -not (Test-Path -LiteralPath $lnkRoot)) { continue }
            $lnks = Get-ChildItem -LiteralPath $lnkRoot -Filter '*Antigravity*.lnk' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 8
            foreach ($lnk in $lnks) {
                try { & $add ($shell.CreateShortcut($lnk.FullName).TargetPath) } catch {}
            }
        }
    } catch {}

    foreach ($raw in $candidates) {
        $resolved = Resolve-AntigravityDirCandidate $raw
        if (-not [string]::IsNullOrWhiteSpace($resolved)) {
            return [pscustomobject]@{ Found = $true; Path = $resolved }
        }
    }
    return [pscustomobject]@{ Found = $false; Path = '' }
}

function Get-BackupDir([string]$TargetApp) {
    $root = Join-Path $env:LOCALAPPDATA ('Antigravity-RU-Patcher\backups\' + $script:ExpectedVersion)
    $defaultApp = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Programs\Antigravity')).TrimEnd('\')
    $resolved = [IO.Path]::GetFullPath($TargetApp).TrimEnd('\')
    if ($resolved.Equals($defaultApp, [StringComparison]::OrdinalIgnoreCase)) { return $root }
    $bytes = [Text.Encoding]::UTF8.GetBytes($resolved.ToLowerInvariant())
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hex = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant().Substring(0, 12)
    } finally { $sha.Dispose() }
    return (Join-Path $root ("custom-" + $hex))
}

function Test-AppTarget([string]$TargetApp, [bool]$AllowRunning = $false) {
    if ([string]::IsNullOrWhiteSpace($TargetApp)) {
        throw "未找到 Antigravity 的位置。请选择已安装 Antigravity $($script:ExpectedVersion) 的文件夹。"
    }
    $exe = Join-Path $TargetApp 'Antigravity.exe'
    $server = Join-Path $TargetApp 'resources\bin\language_server.exe'
    $asar = Join-Path $TargetApp 'resources\app.asar'
    if (!(Test-Path -LiteralPath $exe) -or !(Test-Path -LiteralPath $server) -or !(Test-Path -LiteralPath $asar)) {
        throw '所选文件夹中未找到 Antigravity 安装（需要 Antigravity.exe、resources\app.asar、language_server.exe）。'
    }
    $info = (Get-Item -LiteralPath $exe).VersionInfo
    $v = '{0}.{1}.{2}' -f $info.ProductMajorPart, $info.ProductMinorPart, $info.ProductBuildPart
    if ($v -ne $script:ExpectedVersion) {
        throw "此补丁仅适用于 Antigravity $($script:ExpectedVersion)，检测到的版本为 $v。"
    }
    if (-not $AllowRunning) {
        $resolvedRoot = ([IO.Path]::GetFullPath($TargetApp).TrimEnd('\') + '\').ToLowerInvariant()
        $procs = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
            Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe' OR Name='language_server.exe'" -ErrorAction SilentlyContinue
        } else {
            Get-WmiObject Win32_Process -Filter "Name='Antigravity.exe' OR Name='language_server.exe'" -ErrorAction SilentlyContinue
        }
        foreach ($p in @($procs)) {
            if ($p -and (-not $p.ExecutablePath -or $p.ExecutablePath.ToLowerInvariant().StartsWith($resolvedRoot))) {
                throw '请关闭 Antigravity 后再次点击按钮。'
            }
        }
    }
    return @{ App = $TargetApp; Exe = $exe; Server = $server; Asar = $asar }
}

function Test-WriteAccess([string[]]$Directories) {
    foreach ($dir in $Directories) {
        $probe = Join-Path $dir ('.agy-write-test-' + [guid]::NewGuid().ToString('N') + '.tmp')
        try {
            [IO.File]::WriteAllBytes($probe, [byte[]]@(1))
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        } catch [UnauthorizedAccessException] {
            throw "没有写入 «$dir» 的权限。请关闭 Antigravity，或以管理员身份运行安装程序。"
        } catch {
            throw "无法检查对 «$dir» 的写入权限：$($_.Exception.Message)"
        }
    }
}

function Save-Original([string]$Path, [string]$Destination, [string]$Expected, [string]$Label) {
    if (!(Test-Path -LiteralPath $Destination)) {
        if ((Get-FileSha256 $Path) -eq $Expected) {
            Copy-Item -LiteralPath $Path -Destination $Destination
        } else {
            $filename = if ($Label -eq 'app.asar') { 'app.asar.original' } else { 'language_server.exe.original' }
            $fallback = Join-Path $env:LOCALAPPDATA ("Programs\Antigravity-Patches\backups\$($script:ExpectedVersion)\$filename")
            if ($Label -in @('app.asar', 'language_server.exe') -and (Test-Path -LiteralPath $fallback) -and ((Get-FileSha256 $fallback) -eq $Expected)) {
                Copy-Item -LiteralPath $fallback -Destination $Destination
            } else {
                throw "未找到用于回滚的原始 $Label。请重新安装 Antigravity $($script:ExpectedVersion) 后重试。"
            }
        }
    }
    if ((Get-FileSha256 $Destination) -ne $Expected) {
        throw "$Label 的备份未通过完整性校验。"
    }
}

function Replace-File([string]$Source, [string]$Destination) {
    $temp = Join-Path (Split-Path -Parent $Destination) ([guid]::NewGuid().ToString() + '.tmp')
    try {
        [IO.File]::Copy($Source, $temp, $false)
        [IO.File]::Replace($temp, $Destination, [NullString]::Value)
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}

function Remove-Work([string]$Path) {
    $resolved = [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)
    if ([IO.Path]::GetDirectoryName($resolved) -ne $tempRoot) { throw '临时文件夹不在允许的目录范围内。' }
    if (!(Test-Path -LiteralPath $resolved -PathType Container)) { return }
    $name = [IO.Path]::GetFileName($resolved)
    if ($name -notmatch '^agy-(ru|restore)-[0-9a-f-]{36}$') { throw '临时文件夹名称异常。' }
    Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
}

function Invoke-PatchInstall([string]$TargetApp, [bool]$Russian, [string]$KitRoot) {
    $t = Test-AppTarget $TargetApp
    $server = $t.Server
    $asar = $t.Asar
    Select-RegionBuild $server
    $backup = Get-BackupDir $TargetApp

    $currentRegion = Get-FileSha256 $server
    if ($currentRegion -notin @($script:RegionOriginal, $script:RegionPatched)) {
        throw "区域组件与已验证的 $($script:ExpectedVersion) 版本不一致。"
    }
    $currentAsar = Get-FileSha256 $asar
    if ($Russian -and $currentAsar -notin (@($script:AsarOriginal) + $script:KnownRussianAsars)) {
        throw "界面文件 (app.asar) 与已验证的 $($script:ExpectedVersion) 版本不一致。"
    }

    Test-WriteAccess @((Split-Path -Parent $server), (Split-Path -Parent $asar))
    New-Item -ItemType Directory -Force -Path $backup | Out-Null

    $originalServer = Join-Path $backup 'language_server.original'
    Save-Original $server $originalServer $script:RegionOriginal 'language_server.exe'

    $originalAsar = Join-Path $backup 'app.asar.original'
    if ($Russian) {
        Save-Original $asar $originalAsar $script:AsarOriginal 'app.asar'
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ('agy-ru-' + [guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $stagedServer = Join-Path $work 'language_server.patched'
        $data = [IO.File]::ReadAllBytes($originalServer)
        $count = [RegionPatch]::Apply($data)
        if ($count -ne $script:ExpectedReplacements) {
            throw "区域组件未通过校验（预期替换 $($script:ExpectedReplacements) 处，实际 $count 处）。"
        }
        [IO.File]::WriteAllBytes($stagedServer, $data)
        if ((Get-FileSha256 $stagedServer) -ne $script:RegionPatched) { throw '区域补丁结果未通过校验。' }

        $stagedAsar = $null
        if ($Russian -and $currentAsar -ne $script:AsarRussian) {
            $nodeExe = Join-Path $KitRoot 'runtime\node.exe'
            $locSrc = Join-Path $KitRoot 'localization'
            if (!(Test-Path -LiteralPath $nodeExe) -or !(Test-Path -LiteralPath (Join-Path $locSrc 'localize.cjs'))) {
                throw '未找到本地化文件。请完整解压 ZIP 压缩包后重试。'
            }
            $localizer = Join-Path $work 'localization'
            Copy-Item -LiteralPath $locSrc -Destination $localizer -Recurse
            $fakeApp = Join-Path $work 'app'
            New-Item -ItemType Directory -Force -Path (Join-Path $fakeApp 'resources') | Out-Null
            Copy-Item -LiteralPath $originalAsar -Destination (Join-Path $fakeApp 'resources\app.asar')
            $outText = & $nodeExe (Join-Path $localizer 'localize.cjs') build $fakeApp 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw ("无法准备界面翻译。 " + ($outText | Out-String))
            }
            $stagedAsar = Join-Path $localizer ("backups\" + $script:ExpectedVersion + "\app.asar.preview")
            if ((Get-FileSha256 $stagedAsar) -ne $script:AsarRussian) { throw '翻译构建结果未通过校验。' }
        }

        if ((Get-FileSha256 $server) -ne $currentRegion -or (Get-FileSha256 $asar) -ne $currentAsar) {
            throw '程序文件在准备过程中发生了变化，请重新安装。'
        }

        $rollbackServer = Join-Path $work 'server.rollback'
        Copy-Item -LiteralPath $server -Destination $rollbackServer
        $rollbackAsar = Join-Path $work 'asar.rollback'
        if ($stagedAsar) { Copy-Item -LiteralPath $asar -Destination $rollbackAsar }

        try {
            if ($stagedAsar -and $currentAsar -ne $script:AsarRussian) { Replace-File $stagedAsar $asar }
            if ($currentRegion -ne $script:RegionPatched) { Replace-File $stagedServer $server }
        } catch {
            if ($stagedAsar -and (Test-Path -LiteralPath $rollbackAsar)) { Replace-File $rollbackAsar $asar }
            Replace-File $rollbackServer $server
            throw
        }
    } finally {
        Remove-Work $work
    }

    if ($Russian) { return '区域补丁和界面翻译已安装，可以打开 Antigravity。' }
    if ($currentAsar -in $script:KnownRussianAsars) {
        return '区域补丁已安装（保留了之前安装的界面翻译）。'
    }
    return '区域补丁已安装，可以打开 Antigravity。'
}

function Invoke-PatchRestore([string]$TargetApp, [bool]$Russian) {
    $t = Test-AppTarget $TargetApp
    $server = $t.Server
    $asar = $t.Asar
    Select-RegionBuild $server
    $backup = Get-BackupDir $TargetApp

    $s = Get-FileSha256 $server
    if ($s -notin @($script:RegionOriginal, $script:RegionPatched)) {
        throw "区域组件与已验证的 $($script:ExpectedVersion) 版本不一致。"
    }
    $a = Get-FileSha256 $asar
    $isKnownRussianAsar = ($a -in $script:KnownRussianAsars)
    if ($Russian -and $a -ne $script:AsarOriginal -and -not $isKnownRussianAsar) {
        throw "界面文件与已验证的 $($script:ExpectedVersion) 版本不一致。"
    }

    $savedServer = Join-Path $backup 'language_server.original'
    if ($s -ne $script:RegionOriginal) {
        if (!(Test-Path -LiteralPath $savedServer) -or (Get-FileSha256 $savedServer) -ne $script:RegionOriginal) {
            throw '备份中未找到原始区域组件。'
        }
    }

    $savedAsar = Join-Path $backup 'app.asar.original'
    $restoreAsar = $false
    if ($isKnownRussianAsar) {
        if ((Test-Path -LiteralPath $savedAsar) -and (Get-FileSha256 $savedAsar) -eq $script:AsarOriginal) {
            $restoreAsar = $true
        } else {
            $fallback = Join-Path $env:LOCALAPPDATA ("Programs\Antigravity-Patches\backups\$($script:ExpectedVersion)\app.asar.original")
            if ((Test-Path -LiteralPath $fallback) -and (Get-FileSha256 $fallback) -eq $script:AsarOriginal) {
                $savedAsar = $fallback
                $restoreAsar = $true
            } else {
                throw '备份中未找到原始界面文件 (app.asar)。'
            }
        }
    }

    if ($s -eq $script:RegionOriginal -and -not $restoreAsar) {
        return 'Antigravity 当前已是原始文件。'
    }

    Test-WriteAccess @((Split-Path -Parent $server), (Split-Path -Parent $asar))
    $work = Join-Path ([IO.Path]::GetTempPath()) ('agy-restore-' + [guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        Copy-Item -LiteralPath $server -Destination (Join-Path $work 'server')
        if ($restoreAsar) { Copy-Item -LiteralPath $asar -Destination (Join-Path $work 'asar') }
        try {
            if ($restoreAsar) { Replace-File $savedAsar $asar }
            if ($s -ne $script:RegionOriginal) { Replace-File $savedServer $server }
        } catch {
            if ($restoreAsar) { Replace-File (Join-Path $work 'asar') $asar }
            Replace-File (Join-Path $work 'server') $server
            throw
        }
    } finally {
        Remove-Work $work
    }
    return '已恢复 Antigravity 的原始文件。'
}

function Get-InstallStatus([string]$TargetApp) {
    try {
        $t = Test-AppTarget $TargetApp $true
        Select-RegionBuild $t.Server
        $s = Get-FileSha256 $t.Server
        $a = Get-FileSha256 $t.Asar
        $reg = if ($s -eq $script:RegionPatched) { '已打补丁' } elseif ($s -eq $script:RegionOriginal) { '原版' } else { '未知' }
        $ui = if ($a -eq $script:AsarRussian) { '已翻译（当前）' } elseif ($a -in $script:AsarPrevRussian) { '已翻译（旧版）' } elseif ($a -eq $script:AsarOriginal) { '原版' } else { '未知' }
        return @{ Ok = $true; Text = "已找到：Antigravity $($script:ExpectedVersion)（$reg，界面：$ui）" }
    } catch {
        return @{ Ok = $false; Text = $_.Exception.Message }
    }
}

$explicitPath = -not [string]::IsNullOrWhiteSpace($AppPath)
$detected = if ($explicitPath) { [pscustomobject]@{ Found = $true; Path = $AppPath } } else { Find-AntigravityLocation }
$targetDir = $detected.Path

if ($Action -ne 'gui') {
    switch ($Action) {
        'install' { Write-Output (Invoke-PatchInstall $targetDir ([bool]$WithRussian) $PSScriptRoot) }
        'restore' { Write-Output (Invoke-PatchRestore $targetDir ([bool]$WithRussian)) }
        'status'  {
            $st = Get-InstallStatus $targetDir
            Write-Output $st.Text
            if (-not $st.Ok) { exit 1 }
        }
    }
    return
}

if ($NoGui) { return }

$W = 660; $H = 616

$subHintText = if ($WithRussian) { '区域补丁与界面翻译' } else { '区域补丁' }
$winTitle = "Antigravity $($script:ExpectedVersion) — Liquid Glass"

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$winTitle"
        Width="$W" Height="$H"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="#FFFFFFFF"
        ResizeMode="NoResize"
        FontFamily="Segoe UI">
    <Window.Resources>
        <ControlTemplate x:Key="GlassButtonTemplate" TargetType="Button">
            <Border x:Name="BtnRoot" Background="#FFF2F2F4" BorderBrush="#FFD9D9DE" BorderThickness="1" CornerRadius="12">
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
            </Border>
            <ControlTemplate.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter TargetName="BtnRoot" Property="Background" Value="#FFE8E8EC"/>
                </Trigger>
                <Trigger Property="IsPressed" Value="True">
                    <Setter TargetName="BtnRoot" Property="Background" Value="#FFDDDDDF"/>
                    <Setter TargetName="BtnRoot" Property="Margin" Value="0,1,0,-1"/>
                </Trigger>
                <Trigger Property="IsEnabled" Value="False">
                    <Setter TargetName="BtnRoot" Property="Opacity" Value="0.55"/>
                </Trigger>
            </ControlTemplate.Triggers>
        </ControlTemplate>
    </Window.Resources>
    <Grid x:Name="DragSurface" Width="$W" Height="$H" Background="#FFFFFFFF" UseLayoutRounding="True" SnapsToDevicePixels="True">
        <Border Margin="36,36,36,36" CornerRadius="30" Background="Transparent">
            <Grid>
                <Grid Margin="22,22,22,20">
                    <!-- Clean Header -->
                    <Grid VerticalAlignment="Top" Height="54">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" VerticalAlignment="Center">
                            <TextBlock Text="Antigravity" Foreground="#FF111827" FontSize="23" FontWeight="SemiBold"/>
                            <TextBlock Text="$subHintText" Foreground="#FF4B5563" FontSize="12.5" Margin="0,3,0,0"/>
                        </StackPanel>
                        <Button Grid.Column="1" Width="138" Height="32" Margin="0,0,8,0" VerticalAlignment="Top" Cursor="Hand"
                                x:Name="ConflictsBtn" Template="{StaticResource GlassButtonTemplate}"
                                FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0"
                                ToolTip="检查旧 mod 及 Antigravity DNS 补丁的残留">
                            <TextBlock Text="旧 mod 清理…" Foreground="#FF111827" FontSize="12" FontWeight="SemiBold"/>
                        </Button>
                        <Button Grid.Column="2" Width="32" Height="32" VerticalAlignment="Top" Cursor="Hand"
                                x:Name="CloseBtn" Template="{StaticResource GlassButtonTemplate}"
                                FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0" ToolTip="关闭">
                            <TextBlock Text="✕" Foreground="#FF111827" FontSize="12.5" FontWeight="SemiBold"/>
                        </Button>
                    </Grid>

                    <!-- Path Card -->
                    <Border VerticalAlignment="Top" Margin="0,76,0,0" Height="58" CornerRadius="16"
                            Background="#FFF5F5F6" BorderBrush="#FFE3E3E6" BorderThickness="1">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="16,0,10,0">
                                <TextBlock Text="Antigravity 文件夹" Foreground="#FF6B7280" FontSize="11" FontWeight="SemiBold"/>
                                <TextBox x:Name="PathBox" Background="Transparent" BorderThickness="0"
                                         Foreground="#FF111827" CaretBrush="#FF111827" FontSize="12.5"
                                         Padding="0,2,0,0" VerticalContentAlignment="Center"/>
                            </StackPanel>
                            <Button Grid.Column="1" Width="106" Height="36" Margin="0,0,11,0" Cursor="Hand"
                                    x:Name="BrowseBtn" Template="{StaticResource GlassButtonTemplate}"
                                    FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0">
                                <TextBlock Text="选择…" Foreground="#FF111827" FontSize="12.5" FontWeight="SemiBold"/>
                            </Button>
                        </Grid>
                    </Border>

                    <!-- Action Pills -->
                    <Grid VerticalAlignment="Top" Margin="0,158,0,0" Height="56">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="16"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Button Grid.Column="0" Height="52" Cursor="Hand"
                                x:Name="InstallBtn" Template="{StaticResource GlassButtonTemplate}"
                                FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0">
                            <TextBlock x:Name="InstallLabel" Text="安装" Foreground="#FF111827" FontSize="15" FontWeight="SemiBold"/>
                        </Button>
                        <Button Grid.Column="2" Height="52" Cursor="Hand"
                                x:Name="RestoreBtn" Template="{StaticResource GlassButtonTemplate}"
                                FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0">
                            <TextBlock x:Name="RestoreLabel" Text="还原" Foreground="#FF111827" FontSize="15" FontWeight="SemiBold"/>
                        </Button>
                    </Grid>

                    <!-- Status Card -->
                    <Border VerticalAlignment="Top" Margin="0,232,0,0" Height="68" CornerRadius="16"
                            Background="#FFF8F8F9" BorderBrush="#FFE3E3E6" BorderThickness="1">
                        <Grid Margin="16,10,16,10">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <Ellipse x:Name="StatusDot" Width="10" Height="10" SnapsToDevicePixels="False"
                                         Fill="#22C55E" Margin="0,5,10,0" VerticalAlignment="Top"/>
                                <TextBlock x:Name="StatusText" TextWrapping="Wrap" Foreground="#FF111827" FontSize="12.5"
                                           MaxWidth="492" VerticalAlignment="Center"
                                           Text="安装前请关闭 Antigravity。"/>
                            </StackPanel>
                            <ProgressBar x:Name="BusyBar" Grid.Row="1" Height="4" Margin="0,6,0,0"
                                         IsIndeterminate="True" Visibility="Collapsed"
                                         Foreground="#FF2563EB" Background="#FFE5E7EB" BorderThickness="0"/>
                        </Grid>
                    </Border>

                    <!-- Subtle bottom hint -->
                    <TextBlock VerticalAlignment="Bottom" HorizontalAlignment="Center" Margin="0,0,0,2"
                               Foreground="#FF6B7280" FontSize="11"
                               Text="原始文件备份会自动保存"/>
                </Grid>

                <!-- Auto-detection failure prompt menu -->
                <Border x:Name="NotFoundOverlay" Visibility="Collapsed" CornerRadius="30"
                        Background="#FFFFFFFF" BorderBrush="#FFDADCE0" BorderThickness="1">
                    <Grid Margin="22,22,22,20">
                        <Button Width="32" Height="32" HorizontalAlignment="Right" VerticalAlignment="Top" Cursor="Hand"
                                x:Name="ModalCloseBtn" Template="{StaticResource GlassButtonTemplate}"
                                FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0" ToolTip="关闭">
                            <TextBlock Text="✕" Foreground="#FF111827" FontSize="12.5" FontWeight="SemiBold"/>
                        </Button>
                        <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="460" Margin="10,6,10,6">
                            <Border Width="50" Height="50" CornerRadius="16" HorizontalAlignment="Center"
                                    BorderThickness="1" BorderBrush="#FFE5E5E5" Margin="0,0,0,16">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                        <GradientStop Color="#E6FF9F0A" Offset="0"/>
                                        <GradientStop Color="#E6FF5E3A" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <TextBlock Text="!" Foreground="#FF111827" FontSize="24" FontWeight="Bold"
                                           HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <TextBlock Text="未找到 Antigravity 的位置" Foreground="#FF111827"
                                       FontSize="19" FontWeight="SemiBold" HorizontalAlignment="Center"
                                       TextAlignment="Center"/>
                            <TextBlock Text="启动时无法自动定位 Antigravity 路径。请手动选择安装文件夹（即 Antigravity.exe 所在目录）。"
                                       Foreground="#FF4B5563" FontSize="13" TextWrapping="Wrap" TextAlignment="Center"
                                       Margin="0,10,0,0"/>
                            <TextBlock x:Name="ModalHintText" Visibility="Collapsed"
                                       Foreground="#FFB45309" FontSize="12" TextWrapping="Wrap" TextAlignment="Center"
                                       Margin="0,12,0,0"/>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,22,0,0">
                                <Button Width="212" Height="46" Cursor="Hand"
                                        x:Name="ModalBrowseBtn" Template="{StaticResource GlassButtonTemplate}"
                                        FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0">
                                    <TextBlock Text="选择文件夹…" Foreground="#FF111827" FontSize="14" FontWeight="SemiBold"/>
                                </Button>
                                <Button Width="182" Height="46" Margin="14,0,0,0" Cursor="Hand"
                                        x:Name="ModalManualBtn" Template="{StaticResource GlassButtonTemplate}"
                                        FocusVisualStyle="{x:Null}" Background="Transparent" BorderThickness="0">
                                    <TextBlock Text="手动指定" Foreground="#FF111827" FontSize="14" FontWeight="SemiBold"/>
                                </Button>
                            </StackPanel>
                        </StackPanel>
                    </Grid>
                </Border>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win = [Windows.Markup.XamlReader]::Load($reader)

$DragSurface = $win.FindName('DragSurface')
$ConflictsBtn = $win.FindName('ConflictsBtn')
$CloseBtn = $win.FindName('CloseBtn')
$BrowseBtn = $win.FindName('BrowseBtn')
$InstallBtn = $win.FindName('InstallBtn')
$RestoreBtn = $win.FindName('RestoreBtn')
$PathBox = $win.FindName('PathBox'); $PathBox.Text = $targetDir
$StatusDot = $win.FindName('StatusDot')
$StatusText = $win.FindName('StatusText')
$BusyBar = $win.FindName('BusyBar')
$NotFoundOverlay = $win.FindName('NotFoundOverlay')
$ModalCloseBtn = $win.FindName('ModalCloseBtn')
$ModalBrowseBtn = $win.FindName('ModalBrowseBtn')
$ModalManualBtn = $win.FindName('ModalManualBtn')
$ModalHintText = $win.FindName('ModalHintText')

function Test-InteractiveAncestor($node) {
    $cur = $node
    while ($null -ne $cur) {
        if ($cur -is [System.Windows.Controls.Primitives.ButtonBase] -or
            $cur -is [System.Windows.Controls.Primitives.TextBoxBase]) {
            return $true
        }
        if ($cur -is [System.Windows.Media.Visual] -or $cur -is [System.Windows.Media.Media3D.Visual3D]) {
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        } elseif ($cur -is [System.Windows.DependencyObject]) {
            $cur = [System.Windows.LogicalTreeHelper]::GetParent($cur)
        } else {
            break
        }
    }
    return $false
}

$DragSurface.Add_MouseLeftButtonDown({
    if ($_.Handled -or
        $_.ChangedButton -ne [System.Windows.Input.MouseButton]::Left -or
        $_.ButtonState -ne [System.Windows.Input.MouseButtonState]::Pressed) {
        return
    }
    if (Test-InteractiveAncestor $_.OriginalSource) { return }
    try { $win.DragMove() } catch {}
})
$CloseBtn.Add_Click({ $win.Close() })

function Update-LiveStatus {
    $st = Get-InstallStatus $PathBox.Text.Trim()
    if ($st.Ok) {
        $StatusDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#30D158')
        $StatusText.Text = $st.Text + '。修改前请关闭 Antigravity。'
    } else {
        $StatusDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#FF9F0A')
        $StatusText.Text = $st.Text
    }
}
Update-LiveStatus
$PathBox.Add_LostFocus({ if ($null -eq $script:Worker) { Update-LiveStatus } })
$win.Add_Activated({ if ($null -eq $script:Worker) { Update-LiveStatus } })

function Select-AntigravityFolder {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '请选择已安装 Antigravity 的文件夹（Antigravity.exe 所在目录）'
    $dlg.ShowNewFolderButton = $false
    $cur = $PathBox.Text.Trim()
    if (-not [string]::IsNullOrWhiteSpace($cur) -and (Test-Path -LiteralPath $cur)) {
        $dlg.SelectedPath = $cur
    } else {
        $progDir = Join-Path $env:LOCALAPPDATA 'Programs'
        if (Test-Path -LiteralPath $progDir) { $dlg.SelectedPath = $progDir }
    }
    $owner = New-Object Win32WindowOwner((New-Object System.Windows.Interop.WindowInteropHelper($win)).Handle)
    $result = $dlg.ShowDialog($owner)
    if ($result -eq [System.Windows.Forms.DialogResult]::OK) {
        $picked = $dlg.SelectedPath
        $normalized = Resolve-AntigravityDirCandidate $picked
        if (-not [string]::IsNullOrWhiteSpace($normalized)) { $picked = $normalized }
        $PathBox.Text = $picked
        Update-LiveStatus
        return $picked
    }
    return $null
}

$BrowseBtn.Add_Click({
    if (-not $BrowseBtn.IsEnabled) { return }
    [void](Select-AntigravityFolder)
})

function Open-ConflictsDialog([bool]$AutoSelect = $false, [bool]$ElevateIfPossible = $false) {
    $conflicts = Join-Path $PSScriptRoot 'Conflicts.ps1'
    if (!(Test-Path -LiteralPath $conflicts)) {
        [void][System.Windows.Forms.MessageBox]::Show('未找到旧 mod 检查脚本 (Conflicts.ps1)。', '无法检查', 'OK', 'Warning')
        return
    }
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$conflicts`"")
    if ($AutoSelect) { $argsList += '-AutoSelect' }
    $curPath = $PathBox.Text.Trim()
    if (-not [string]::IsNullOrWhiteSpace($curPath)) {
        $argsList += @('-AppPath', "`"$curPath`"")
    }
    if ($ElevateIfPossible) {
        try {
            Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList -Verb RunAs
            return
        } catch {}
    }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList
}

$ConflictsBtn.Add_Click({
    if (-not $ConflictsBtn.IsEnabled) { return }
    Open-ConflictsDialog $false $false
})

$ModalCloseBtn.Add_Click({ $win.Close() })
$ModalManualBtn.Add_Click({
    $NotFoundOverlay.Visibility = 'Collapsed'
    $PathBox.Focus()
})
$ModalBrowseBtn.Add_Click({
    $picked = Select-AntigravityFolder
    if ([string]::IsNullOrWhiteSpace($picked)) { return }
    if (Test-AntigravityDir $picked) {
        $ModalHintText.Visibility = 'Collapsed'
        $NotFoundOverlay.Visibility = 'Collapsed'
    } else {
        $ModalHintText.Text = "所选文件夹 ($picked) 中未找到 Antigravity 安装。请选择包含 Antigravity.exe 的文件夹。"
        $ModalHintText.Visibility = 'Visible'
    }
})

if ((-not $explicitPath) -and (-not $detected.Found)) {
    $NotFoundOverlay.Visibility = 'Visible'
}

$script:Worker = $null
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(80)

function Set-Busy([bool]$busy) {
    $InstallBtn.IsEnabled = -not $busy
    $RestoreBtn.IsEnabled = -not $busy
    $BrowseBtn.IsEnabled = -not $busy
    $ConflictsBtn.IsEnabled = -not $busy
    $PathBox.IsReadOnly = $busy
    $BusyBar.Visibility = if ($busy) { 'Visible' } else { 'Collapsed' }
}

$script:Timer.Add_Tick({
    if ($null -eq $script:Worker -or -not $script:Worker.Handle.IsCompleted) { return }
    $script:Timer.Stop()
    $w = $script:Worker
    $script:Worker = $null
    Set-Busy $false
    try {
        $out = $w.Ps.EndInvoke($w.Handle)
        $msg = ($out | Select-Object -Last 1)
        if ([string]::IsNullOrWhiteSpace($msg)) { $msg = '操作完成。' }
        $StatusDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#30D158')
        $StatusText.Text = $msg
        [void][System.Windows.Forms.MessageBox]::Show($msg, '完成', 'OK', 'Information')
    } catch {
        $errMsg = $_.Exception.InnerException.Message
        if ([string]::IsNullOrWhiteSpace($errMsg)) { $errMsg = $_.Exception.Message }
        $StatusDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#FF453A')
        $StatusText.Text = $errMsg
        [void][System.Windows.Forms.MessageBox]::Show($errMsg, '操作失败', 'OK', 'Warning')
    } finally {
        $w.Ps.Dispose()
        $w.Pool.Close()
        $w.Pool.Dispose()
    }
})

function Start-Action([bool]$rollback) {
    if ($null -ne $script:Worker) { return }
    $chosen = $PathBox.Text.Trim()
    Set-Busy $true
    $StatusDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#64D2FF')
    $StatusText.Text = if ($rollback) { '正在还原原始文件…' } elseif ($WithRussian) { '正在校验文件并构建界面翻译…' } else { '正在应用区域补丁…' }

    $pool = [RunspaceFactory]::CreateRunspacePool(1, 1)
    $pool.Open()
    $ps = [PowerShell]::Create()
    $ps.RunspacePool = $pool
    [void]$ps.AddScript({
        param($scriptFile, $dir, $ru, $doRestore)
        $ErrorActionPreference = 'Stop'
        $act = if ($doRestore) { 'restore' } else { 'install' }
        & $scriptFile -Action $act -AppPath $dir -WithRussian:$ru
    }).AddArgument($PSCommandPath).AddArgument($chosen).AddArgument([bool]$WithRussian).AddArgument($rollback)

    $handle = $ps.BeginInvoke()
    $script:Worker = @{ Ps = $ps; Pool = $pool; Handle = $handle }
    $script:Timer.Start()
}

$InstallBtn.Add_Click({ Start-Action $false })
$RestoreBtn.Add_Click({ Start-Action $true })

$script:ConflictScanDone = $false
$script:ConflictWorker = $null
$script:ConflictTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ConflictTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:ConflictTimer.Add_Tick({
    if ($null -eq $script:ConflictWorker -or -not $script:ConflictWorker.Handle.IsCompleted) { return }
    $script:ConflictTimer.Stop()
    $cw = $script:ConflictWorker
    $script:ConflictWorker = $null
    try {
        $jsonText = ($cw.Ps.EndInvoke($cw.Handle) | Out-String)
        $scan = $jsonText | ConvertFrom-Json
        $candidates = if ($scan -and $scan.Candidates) { @($scan.Candidates) } else { @() }
        if ($candidates.Count -gt 0) {
            $count = $candidates.Count
            $preview = @($candidates | Select-Object -First 7 | ForEach-Object { '• ' + $_.Label })
            if ($count -gt 7) { $preview += "• … 以及另外 $($count - 7) 项" }
            $needsAdmin = (@($candidates | Where-Object { $_.NeedsAdmin }).Count -gt 0) -and (-not $scan.Administrator)
            $adminNote = if ($needsAdmin) { "`r`n停止系统进程、删除受保护的文件夹/规则需要管理员权限确认 (UAC)。" } else { '' }
            $promptText = "检测到 Antigravity 旧 mod 和 DNS 补丁组件（$count 项）：`r`n`r`n" + ($preview -join "`r`n") + "`r`n`r`n现在打开窗口进行清理吗？删除前会自动创建备份；未经你确认不会删除任何内容。$adminNote"
            $answer = [System.Windows.Forms.MessageBox]::Show(
                $promptText,
                '发现 Antigravity 旧 mod 和进程',
                'YesNo',
                'Warning'
            )
            if ($answer -eq [System.Windows.Forms.DialogResult]::Yes) {
                Open-ConflictsDialog $true $needsAdmin
            }
        }
    } catch {
        # Keep installer responsive even if background conflict probe fails
    } finally {
        $cw.Ps.Dispose()
        $cw.Pool.Close()
        $cw.Pool.Dispose()
    }
})

$win.Add_ContentRendered({
    if ($SkipConflictScan -or $script:ConflictScanDone) { return }
    $script:ConflictScanDone = $true
    $conflicts = Join-Path $PSScriptRoot 'Conflicts.ps1'
    if (!(Test-Path -LiteralPath $conflicts)) { return }
    try {
        $pool = [RunspaceFactory]::CreateRunspacePool(1, 1)
        $pool.Open()
        $ps = [PowerShell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript({
            param($scriptPath, $appDir)
            if ([string]::IsNullOrWhiteSpace($appDir)) {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $scriptPath -ReadOnly
            } else {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $scriptPath -ReadOnly -AppPath $appDir
            }
        }).AddArgument($conflicts).AddArgument($PathBox.Text.Trim())
        $handle = $ps.BeginInvoke()
        $script:ConflictWorker = @{ Ps = $ps; Pool = $pool; Handle = $handle }
        $script:ConflictTimer.Start()
    } catch {}
})

[void]$win.ShowDialog()
