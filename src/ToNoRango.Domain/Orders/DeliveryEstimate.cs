namespace ToNoRango.Domain.Orders;

public sealed record TimeEstimate(int MinMinutes, int MaxMinutes);

/// <summary>How long an order takes, from what the store really did lately.</summary>
public static class DeliveryEstimator
{
    private const int MinimumSamples = 5;

    /// <summary>The usual time up to the slower one (8 in 10 orders), in steps of five minutes. Null with too little history.</summary>
    public static TimeEstimate? FromDurations(IEnumerable<double> minutes)
    {
        // Under five minutes is a counter sale and over four hours is an order someone forgot to close.
        var sorted = minutes.Where(value => value is >= 5 and <= 240).Order().ToList();

        if (sorted.Count < MinimumSamples)
        {
            return null;
        }

        var usual = RoundUp(sorted[(sorted.Count - 1) / 2]);
        var slow = RoundUp(sorted[(int)Math.Ceiling((sorted.Count - 1) * 0.8)]);

        return new TimeEstimate(usual, Math.Max(slow, usual + 5));
    }

    public static TimeEstimate FromZone(int minutes) => new(RoundUp(minutes), RoundUp(minutes) + 15);

    private static int RoundUp(double minutes) => (int)Math.Ceiling(minutes / 5) * 5;
}
