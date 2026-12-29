/** Pulls the two strongest non-grey colours out of an uploaded logo. */
export async function extractLogoPalette(file: File): Promise<string[]> {
  const bitmap = await createImageBitmap(file);
  const canvas = document.createElement("canvas");
  canvas.width = 48;
  canvas.height = 48;
  const ctx = canvas.getContext("2d");
  if (!ctx) return [];
  ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  const { data } = ctx.getImageData(0, 0, canvas.width, canvas.height);
  const buckets = new Map<
    string,
    { count: number; r: number; g: number; b: number }
  >();
  for (let i = 0; i < data.length; i += 4) {
    const alpha = data[i + 3];
    if (alpha < 128) continue;
    const r = data[i];
    const g = data[i + 1];
    const b = data[i + 2];
    const max = Math.max(r, g, b);
    const min = Math.min(r, g, b);
    if (max - min < 26 || max < 48) continue;
    const key = `${r >> 4}-${g >> 4}-${b >> 4}`;
    const entry = buckets.get(key) ?? { count: 0, r: 0, g: 0, b: 0 };
    entry.count += 1;
    entry.r += r;
    entry.g += g;
    entry.b += b;
    buckets.set(key, entry);
  }
  return [...buckets.values()]
    .sort((a, b) => b.count - a.count)
    .slice(0, 2)
    .map((entry) => {
      const channels = [entry.r, entry.g, entry.b].map((sum) =>
        Math.round(sum / entry.count)
          .toString(16)
          .padStart(2, "0"),
      );
      return ("#" + channels.join("")).toUpperCase();
    });
}
