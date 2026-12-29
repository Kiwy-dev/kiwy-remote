namespace KiwyRemote;

// A retry is scoped to the exact persistent grants of the interrupted run.
// Never turn a temporary approval, a new grant or a new VPN identity into auto-start.
internal sealed class Recovery
{
    static readonly int[] Delays = [2, 4, 8, 16, 30, 60];
    readonly HashSet<Grant> approved;
    int attempts;
    public string Host { get; }
    public long NextTick { get; private set; }

    public Recovery(string host, IEnumerable<Grant> active)
    {
        Host = host;
        approved = active.Where(g => g.Remember && g.Self == host).ToHashSet();
    }
    public Grant[] Eligible(IEnumerable<Grant> saved, string host, IEnumerable<string> peers, long now) =>
        host == Host ? Grant.Select(saved.Where(approved.Contains), host, peers, now) : [];

    public int Schedule(long tick, long now)
    {
        if (attempts >= Delays.Length || !approved.Any(g => g.Valid(Host, now))) return 0;
        int delay = Delays[attempts++];
        NextTick = tick + delay * 1000L;
        return delay;
    }
}
