// Round trips per second through wings.invoke: sequential, and 64 calls in flight; emits per second.
const N = 5000;
const rate = (start) => N / ((performance.now() - start) / 1000);

window.addEventListener('DOMContentLoaded', async () => {
  for (let i = 0; i < 200; i++) await wings.invoke('ping'); // warm-up

  let start = performance.now();
  for (let i = 0; i < N; i++) await wings.invoke('ping');
  const sequentialPerSecond = rate(start);

  start = performance.now();
  for (let i = 0; i < N; i += 64) {
    await Promise.all(Array.from({ length: Math.min(64, N - i) }, () => wings.invoke('ping')));
  }
  const concurrentPerSecond = rate(start);

  start = performance.now();
  const sends = [];
  for (let i = 0; i < N; i++) sends.push(wings.emit('tick', i));
  await Promise.all(sends);
  const emitPerSecond = rate(start);

  await wings.invoke('report', { sequentialPerSecond, concurrentPerSecond, emitPerSecond });
});
