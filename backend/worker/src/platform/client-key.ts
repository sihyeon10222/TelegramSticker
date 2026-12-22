// One IPv6 line owns at least a /64 and can rotate through it, so only that prefix identifies a client.
export function clientKey(request: Request): string {
  const address = request.headers.get('cf-connecting-ip') ?? 'local';
  const groups = address.includes(':') ? ipv6Groups(address) : undefined;
  if (!groups) return address;
  return mappedIPv4(groups) ?? `${groups.slice(0, 4).join(':')}::/64`;
}

function ipv6Groups(address: string): string[] | undefined {
  // The URL parser validates the address and yields one spelling: lowercase, no leading zeros, hex only.
  if (!URL.canParse(`http://[${address}]`)) return undefined;
  const [head, tail] = new URL(`http://[${address}]`).hostname.slice(1, -1).split('::')
    .map(part => part.split(':').filter(Boolean));
  if (!tail) return head;
  return [...head, ...Array<string>(8 - head.length - tail.length).fill('0'), ...tail];
}

// All of ::ffff:0:0/96 has the same first 64 bits; without this every such client would share one key.
function mappedIPv4(groups: string[]): string | undefined {
  if (groups.slice(0, 6).join(':') !== '0:0:0:0:0:ffff') return undefined;
  return groups.slice(6).map(group => parseInt(group, 16)).flatMap(value => [value >> 8, value & 255]).join('.');
}
