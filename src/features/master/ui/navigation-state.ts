export function resolvePreservedSelection<T extends { id: string }>(
  currentId: string | null,
  rows: T[],
): string | null {
  return currentId && rows.some((row) => row.id === currentId) ? currentId : (rows[0]?.id ?? null);
}

export function resolveReturnScrollPosition(savedPosition: number): number {
  return Number.isFinite(savedPosition) ? Math.max(0, savedPosition) : 0;
}
