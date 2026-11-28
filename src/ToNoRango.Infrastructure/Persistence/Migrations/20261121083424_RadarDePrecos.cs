using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class RadarDePrecos : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.EnsureSchema(
                name: "radar");

            migrationBuilder.CreateTable(
                name: "alerts",
                schema: "radar",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ProductId = table.Column<Guid>(type: "uuid", nullable: false),
                    MarketId = table.Column<Guid>(type: "uuid", nullable: false),
                    PriceInCents = table.Column<long>(type: "bigint", nullable: false),
                    ReferencePriceInCents = table.Column<long>(type: "bigint", nullable: false),
                    UnitsPerPack = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    AcknowledgedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    DispatchedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_alerts", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "dispatches",
                schema: "radar",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    AlertId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    Phone = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    Text = table.Column<string>(type: "text", maxLength: 512, nullable: false),
                    Status = table.Column<int>(type: "integer", nullable: false),
                    Attempts = table.Column<int>(type: "integer", nullable: false),
                    Problem = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: true),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    SentAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_dispatches", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "markets",
                schema: "radar",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    City = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    Kind = table.Column<int>(type: "integer", nullable: false),
                    CollectUrlTemplate = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    PricePath = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: true),
                    AnchorPostalCode = table.Column<string>(type: "character varying(8)", maxLength: 8, nullable: true),
                    FlyerUrl = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    IsActive = table.Column<bool>(type: "boolean", nullable: false),
                    ConsecutiveFailures = table.Column<int>(type: "integer", nullable: false),
                    PausedUntil = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastCollectedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastProblem = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_markets", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "offers",
                schema: "radar",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ProductId = table.Column<Guid>(type: "uuid", nullable: false),
                    MarketId = table.Column<Guid>(type: "uuid", nullable: false),
                    PriceInCents = table.Column<long>(type: "bigint", nullable: false),
                    Source = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: false),
                    CollectedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_offers", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "products",
                schema: "radar",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    Ean = table.Column<string>(type: "character varying(14)", maxLength: 14, nullable: false),
                    ReferencePriceInCents = table.Column<long>(type: "bigint", nullable: false),
                    UnitsPerPack = table.Column<int>(type: "integer", nullable: false),
                    IsActive = table.Column<bool>(type: "boolean", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_products", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "purchases",
                schema: "radar",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    ProductName = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    Ean = table.Column<string>(type: "character varying(14)", maxLength: 14, nullable: false),
                    Source = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: false),
                    Quantity = table.Column<int>(type: "integer", nullable: false),
                    UnitPriceInCents = table.Column<long>(type: "bigint", nullable: false),
                    ReferencePriceInCents = table.Column<long>(type: "bigint", nullable: false),
                    SalePriceInCents = table.Column<long>(type: "bigint", nullable: true),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_purchases", x => x.Id);
                });

            migrationBuilder.CreateIndex(
                name: "IX_alerts_CreatedAt",
                schema: "radar",
                table: "alerts",
                column: "CreatedAt");

            migrationBuilder.CreateIndex(
                name: "IX_alerts_ProductId_MarketId_CreatedAt",
                schema: "radar",
                table: "alerts",
                columns: new[] { "ProductId", "MarketId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_dispatches_AlertId_EstablishmentId",
                schema: "radar",
                table: "dispatches",
                columns: new[] { "AlertId", "EstablishmentId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_dispatches_Status_CreatedAt",
                schema: "radar",
                table: "dispatches",
                columns: new[] { "Status", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_offers_ProductId_MarketId_CollectedAt",
                schema: "radar",
                table: "offers",
                columns: new[] { "ProductId", "MarketId", "CollectedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_products_Ean",
                schema: "radar",
                table: "products",
                column: "Ean",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_purchases_EstablishmentId_CreatedAt",
                schema: "radar",
                table: "purchases",
                columns: new[] { "EstablishmentId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_purchases_TenantId",
                schema: "radar",
                table: "purchases",
                column: "TenantId");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "alerts",
                schema: "radar");

            migrationBuilder.DropTable(
                name: "dispatches",
                schema: "radar");

            migrationBuilder.DropTable(
                name: "markets",
                schema: "radar");

            migrationBuilder.DropTable(
                name: "offers",
                schema: "radar");

            migrationBuilder.DropTable(
                name: "products",
                schema: "radar");

            migrationBuilder.DropTable(
                name: "purchases",
                schema: "radar");
        }
    }
}
