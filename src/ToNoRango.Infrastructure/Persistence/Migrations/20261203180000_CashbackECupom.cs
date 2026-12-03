using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Store cashback and the first-purchase rule of coupons.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261203180000_CashbackECupom")]
    public partial class CashbackECupom : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(name: "FirstOrderOnly", schema: "marketing", table: "coupons", type: "boolean", nullable: false, defaultValue: false);

            migrationBuilder.CreateTable(
                name: "cashback_settings",
                schema: "marketing",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    IsEnabled = table.Column<bool>(type: "boolean", nullable: false),
                    Percent = table.Column<int>(type: "integer", nullable: false),
                    ValidDays = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table => table.PrimaryKey("PK_cashback_settings", column => column.Id));

            migrationBuilder.CreateTable(
                name: "cashback_accounts",
                schema: "marketing",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    PhoneKey = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    BalanceInCents = table.Column<long>(type: "bigint", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    CodeHash = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    CodeSentAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    CodeAttempts = table.Column<int>(type: "integer", nullable: false),
                    TokenHash = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    TokenExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    xmin = table.Column<uint>(type: "xid", rowVersion: true, nullable: false)
                },
                constraints: table => table.PrimaryKey("PK_cashback_accounts", column => column.Id));

            migrationBuilder.CreateTable(
                name: "cashback_entries",
                schema: "marketing",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    AccountId = table.Column<Guid>(type: "uuid", nullable: false),
                    OrderId = table.Column<Guid>(type: "uuid", nullable: false),
                    Kind = table.Column<int>(type: "integer", nullable: false),
                    AmountInCents = table.Column<long>(type: "bigint", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table => table.PrimaryKey("PK_cashback_entries", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_cashback_settings_EstablishmentId", schema: "marketing", table: "cashback_settings", column: "EstablishmentId", unique: true);
            migrationBuilder.CreateIndex(name: "IX_cashback_settings_TenantId", schema: "marketing", table: "cashback_settings", column: "TenantId");
            migrationBuilder.CreateIndex(name: "IX_cashback_accounts_EstablishmentId_PhoneKey", schema: "marketing", table: "cashback_accounts", columns: new[] { "EstablishmentId", "PhoneKey" }, unique: true);
            migrationBuilder.CreateIndex(name: "IX_cashback_accounts_TenantId", schema: "marketing", table: "cashback_accounts", column: "TenantId");
            migrationBuilder.CreateIndex(name: "IX_cashback_entries_OrderId_Kind", schema: "marketing", table: "cashback_entries", columns: new[] { "OrderId", "Kind" }, unique: true);
            migrationBuilder.CreateIndex(name: "IX_cashback_entries_AccountId", schema: "marketing", table: "cashback_entries", column: "AccountId");
            migrationBuilder.CreateIndex(name: "IX_cashback_entries_TenantId", schema: "marketing", table: "cashback_entries", column: "TenantId");
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(name: "FirstOrderOnly", schema: "marketing", table: "coupons");
            migrationBuilder.DropTable(name: "cashback_entries", schema: "marketing");
            migrationBuilder.DropTable(name: "cashback_accounts", schema: "marketing");
            migrationBuilder.DropTable(name: "cashback_settings", schema: "marketing");
        }
    }
}
