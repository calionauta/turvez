// Portable: no `apps` import, no server needed to test it.
export function echoOf(input: string): { pong: boolean; echo: string } {
  return { pong: true, echo: input };
}
