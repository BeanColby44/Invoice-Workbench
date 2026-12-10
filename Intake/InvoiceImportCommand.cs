namespace InvoiceWorkbench;

internal static class InvoiceImportCommand
{
    public static async Task<int> RunAsync(string path, string? connectionString)
    {
        if (string.IsNullOrWhiteSpace(connectionString))
        {
            Console.Error.WriteLine("Set ConnectionStrings__Invoices before running batch intake.");
            return 2;
        }

        try
        {
            await using var stream = File.OpenRead(path);
            var file = new FormFile(stream, 0, stream.Length, "invoice", Path.GetFileName(path));
            var (rows, issues) = await InvoiceIntakeCsv.ReadAsync(file, CancellationToken.None);
            if (issues.Count > 0)
                return Reject(issues);

            var result = await new SqlInvoiceStore(connectionString).ImportAsync(rows, CancellationToken.None);
            if (result.BatchId is not long id)
                return Reject(result.Issues);

            Console.WriteLine($"Imported invoice batch {id} ({rows.Count} input rows).");
            return 0;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or
            Microsoft.Data.SqlClient.SqlException or ArgumentException)
        {
            Console.Error.WriteLine($"Invoice batch failed ({error.GetType().Name}). Check file access and database connectivity.");
            return 1;
        }
    }

    private static int Reject(IReadOnlyList<InvoiceIntakeIssue> issues)
    {
        foreach (var issue in issues)
            Console.Error.WriteLine(issue.Row is int row ? $"Line {row}: {issue.Message}" : issue.Message);
        return 2;
    }
}
