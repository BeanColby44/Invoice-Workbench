# Invoice Workbench

An ASP.NET Core app for matching invoices to purchase orders, reviewing discrepancies, and reporting on open and resolved exceptions.

Run with the .NET 10 SDK using `dotnet run` and open the URL printed in the terminal. The app starts with synthetic data. To use SQL Server locally, apply the schema, procedure, and seed scripts in `sql/` and set the `Invoices` connection string in Development.

Browser tests are in `tests/`. The SSRS report and SSIS package generator are in `integrations/`.
