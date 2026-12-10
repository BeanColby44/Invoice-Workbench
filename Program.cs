using InvoiceWorkbench;

if (args.FirstOrDefault() == "--import-csv")
{
    if (args.Length != 2)
    {
        Console.Error.WriteLine("Usage: InvoiceWorkbench --import-csv <path>");
        Environment.ExitCode = 2;
        return;
    }

    Environment.ExitCode = await InvoiceImportCommand.RunAsync(
        args[1], Environment.GetEnvironmentVariable("ConnectionStrings__Invoices"));
    return;
}

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddRazorPages();
var connectionString = builder.Configuration.GetConnectionString("Invoices");
if (string.IsNullOrWhiteSpace(connectionString))
{
    AddWorkbenchStore(builder.Services, _ => new DemoInvoiceStore());
}
else
{
    if (!builder.Environment.IsDevelopment())
        throw new InvalidOperationException("SQL mode requires a local Development environment.");
    AddWorkbenchStore(builder.Services, _ => new SqlInvoiceStore(connectionString));
}

var app = builder.Build();
app.UseStaticFiles();
app.MapRazorPages();
app.Run();

static void AddWorkbenchStore<TStore>(IServiceCollection services, Func<IServiceProvider, TStore> createStore)
    where TStore : class, IInvoiceStore, IInvoiceIntakeStore, IInvoiceReportStore, IPurchaseOrderStore
{
    services.AddSingleton(createStore);
    services.AddSingleton<IInvoiceStore>(provider => provider.GetRequiredService<TStore>());
    services.AddSingleton<IInvoiceIntakeStore>(provider => provider.GetRequiredService<TStore>());
    services.AddSingleton<IInvoiceReportStore>(provider => provider.GetRequiredService<TStore>());
    services.AddSingleton<IPurchaseOrderStore>(provider => provider.GetRequiredService<TStore>());
}
