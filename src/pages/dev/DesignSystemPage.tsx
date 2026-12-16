/**
 * Design-system showcase — DEV only.
 *
 * Renders the real token modules and the canonical primitives/composites, so a
 * change to a token shows up here before it reaches a screen. Reached only
 * through `/dev/design-system`, which returns NotFound outside `import.meta.env.DEV`.
 */
import { useEffect, useState, type ReactNode } from 'react';
import {
  colorTokens,
  radiusTokens,
  spacingScale,
  typographyTokens,
  elevationTokens,
  motionDuration,
} from '@/ui';
import { PrimitivesGallery } from '@/ui/primitives/__demo__/PrimitivesGallery';
import { CompositesGallery } from '@/ui/composites/__demo__/CompositesGallery';
import { Button } from '@/ui';
import { Moon, Sun } from 'lucide-react';
import { ContrastTable, StatesGallery, Changelog } from './DesignSystemLive';
import { useLayout } from '@/ui/providers/LayoutProvider';

function flatten(prefix: string, value: unknown, out: Array<{ name: string; value: string }>) {
  if (typeof value === 'string') {
    out.push({ name: prefix, value });
    return out;
  }
  if (value && typeof value === 'object') {
    for (const [key, child] of Object.entries(value as Record<string, unknown>)) {
      flatten(prefix ? `${prefix}.${key}` : key, child, out);
    }
  }
  return out;
}

function Section({ title, note, children }: { title: string; note?: string; children: ReactNode }) {
  return (
    <section className="mb-10">
      <h2 className="mb-1 text-lg font-bold">{title}</h2>
      {note && <p className="mb-4 text-xs text-muted-foreground">{note}</p>}
      {children}
    </section>
  );
}

export default function DesignSystemPage() {
  // Read the theme the app actually resolved (the provider owns the `dark`
  // class), instead of keeping a private copy. A private copy printed the
  // light numbers while the app was dark.
  const { setThemeMode } = useLayout();
  const [dark, setDark] = useState(
    () => typeof document !== 'undefined' && document.documentElement.classList.contains('dark'),
  );

  useEffect(() => {
    const root = document.documentElement;
    const obs = new MutationObserver(() => setDark(root.classList.contains('dark')));
    obs.observe(root, { attributes: true, attributeFilter: ['class'] });
    return () => obs.disconnect();
  }, []);

  useEffect(() => {
    if (new URLSearchParams(window.location.search).get('theme') === 'dark') setThemeMode('dark');
  }, [setThemeMode]);

  const toggleTheme = () => setThemeMode(dark ? 'light' : 'dark');

  const colors = flatten('', colorTokens, []);
  const radii = Object.entries(radiusTokens);
  const shadows = Object.entries(elevationTokens);
  const typeSizes = Object.entries(typographyTokens.fontSize ?? {});
  const spacing = Object.entries(spacingScale).slice(0, 14);

  return (
    <div className="min-h-screen bg-background p-8 text-foreground" dir="rtl">
      <header className="mb-8 flex items-center justify-between border-b border-border pb-4">
        <div>
          <h1 className="text-2xl font-bold">نظام التصميم — نظرة</h1>
          <p className="text-xs text-muted-foreground">
            من ملفات التوكنز الحقيقية · {colors.length} لون · {radii.length} استدارة · {spacing.length} مسافة ·{' '}
            {shadows.length} ظل
          </p>
        </div>
        <Button variant="outline" onClick={toggleTheme}>
          {dark ? <Sun className="ms-2 h-4 w-4" /> : <Moon className="ms-2 h-4 w-4" />}
          {dark ? 'فاتح' : 'غامق'}
        </Button>
      </header>

      <Section title="الألوان الدلالية" note="كل لون مربوط بمتغير CSS واحد، وتغييره هنا يغيّر الشاشات كلها">
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
          {colors.map((c) => (
            <div key={c.name} className="rounded-lg border border-border p-2">
              <div className="mb-2 h-12 w-full rounded-md border border-border" style={{ background: c.value }} />
              <div className="text-xs font-medium" dir="ltr">
                {c.name}
              </div>
              <div className="truncate text-[10px] text-muted-foreground" dir="ltr">
                {c.value}
              </div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="الخط" note="مقياس واحد للنصوص، وأوزان محددة">
        <div className="space-y-2">
          {typeSizes.map(([name, value]) => (
            <div key={name} className="flex items-baseline gap-3 border-b border-border/50 pb-1">
              <span className="w-16 shrink-0 text-[10px] text-muted-foreground" dir="ltr">
                {name}
              </span>
              <span style={{ fontSize: String(value) }}>فاتورة مبيعات — شركة أولاد الشيخ</span>
            </div>
          ))}
        </div>
      </Section>

      <Section title="المسافات" note="شبكة 4px">
        <div className="space-y-1">
          {spacing.map(([name, value]) => (
            <div key={name} className="flex items-center gap-3">
              <span className="w-10 shrink-0 text-[10px] text-muted-foreground" dir="ltr">
                {name}
              </span>
              <div className="h-3 rounded-sm bg-primary" style={{ width: String(value) }} />
              <span className="text-[10px] text-muted-foreground" dir="ltr">
                {value}
              </span>
            </div>
          ))}
        </div>
      </Section>

      <Section title="الاستدارة والظلال">
        <div className="mb-6 flex flex-wrap items-end gap-4">
          {radii.map(([name, value]) => (
            <div key={name} className="text-center">
              <div
                className="mb-1 h-16 w-16 border border-border bg-muted"
                style={{ borderRadius: String(value) }}
              />
              <span className="text-[10px] text-muted-foreground" dir="ltr">
                {name}
              </span>
            </div>
          ))}
        </div>
        <div className="flex flex-wrap gap-4">
          {shadows.map(([name, value]) => (
            <div key={name} className="rounded-lg bg-card p-4 text-center" style={{ boxShadow: String(value) }}>
              <span className="text-[10px] text-muted-foreground" dir="ltr">
                {name}
              </span>
            </div>
          ))}
        </div>
      </Section>

      <Section title="الحركة" note="مدد موحّدة للانتقالات">
        <div className="flex flex-wrap gap-3">
          {Object.entries(motionDuration).map(([name, value]) => (
            <div key={name} className="rounded-md border border-border px-3 py-2 text-xs" dir="ltr">
              {name}: {String(value)}
            </div>
          ))}
        </div>
      </Section>

      <Section title="التباين المقاس" note="نسب WCAG محسوبة من نفس متغيرات CSS في السمة الحالية — مش أرقام مكتوبة">
        <ContrastTable themeKey={dark ? 'dark' : 'light'} />
      </Section>

      <Section title="الحالات" note="نفس مكوّنات الشاشات بحالاتها السبعة: عادي · مرور · ضغط · معطّل · تحميل · خطأ · فاضٍ">
        <StatesGallery />
      </Section>

      <Section title="سجل التغييرات" note="إيه اللي اتغير وإمتى — البنود اللي اتنفذت في نظام التصميم">
        <Changelog />
      </Section>

      <Section title="المكوّنات الأساسية" note="Primitives — نفس الكود اللي الشاشات بتستخدمه">
        <PrimitivesGallery />
      </Section>

      <Section title="المكوّنات المركّبة" note="Composites — جداول ونماذج وحالات جاهزة">
        <CompositesGallery />
      </Section>
    </div>
  );
}
