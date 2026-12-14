// Pure date calculation for an already verified operational delivery event.
// The caller must establish the event's authenticity and organization on the server.
export function initialMonthlyServicePeriod(deliveredOn: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(deliveredOn)) {
    throw new Error("Data de entrega inválida.");
  }
  const [year, month, day] = deliveredOn.split("-").map(Number);
  const start = new Date(Date.UTC(year, month - 1, day));
  if (year < 1000 || year > 9998 || start.toISOString().slice(0, 10) !== deliveredOn) {
    throw new Error("Data de entrega inválida.");
  }

  // Match PostgreSQL date + interval '1 month': clamp to the target month's last day.
  const lastDay = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  const end = new Date(Date.UTC(year, month, Math.min(day, lastDay)));
  return {
    periodStart: deliveredOn,
    periodEnd: end.toISOString().slice(0, 10),
  };
}
