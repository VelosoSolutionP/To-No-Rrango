using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Quotations with suppliers: the list, each proposal, its attached document and the negotiation.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261203230000_Cotacoes")]
    public partial class Cotacoes : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "quotations",
                schema: "inventory",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    Title = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    Status = table.Column<int>(type: "integer", nullable: false),
                    MayMentionCompetition = table.Column<bool>(type: "boolean", nullable: false),
                    LinesJson = table.Column<string>(type: "text", nullable: false),
                    Deadline = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ClosedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    BoughtInCents = table.Column<long>(type: "bigint", nullable: false),
                    SavedInCents = table.Column<long>(type: "bigint", nullable: false),
                    xmin = table.Column<uint>(type: "xid", rowVersion: true, nullable: false)
                },
                constraints: table => table.PrimaryKey("PK_quotations", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_quotations_EstablishmentId_CreatedAt", schema: "inventory", table: "quotations", columns: new[] { "EstablishmentId", "CreatedAt" });
            migrationBuilder.CreateIndex(name: "IX_quotations_TenantId", schema: "inventory", table: "quotations", column: "TenantId");

            migrationBuilder.CreateTable(
                name: "quotation_bids",
                schema: "inventory",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    QuotationId = table.Column<Guid>(type: "uuid", nullable: false),
                    SupplierId = table.Column<Guid>(type: "uuid", nullable: false),
                    SupplierName = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    Phone = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: true),
                    Token = table.Column<string>(type: "character varying(48)", maxLength: 48, nullable: false),
                    Status = table.Column<int>(type: "integer", nullable: false),
                    Round = table.Column<int>(type: "integer", nullable: false),
                    OffersJson = table.Column<string>(type: "text", nullable: false),
                    FreightInCents = table.Column<long>(type: "bigint", nullable: false),
                    DeliveryDays = table.Column<int>(type: "integer", nullable: true),
                    PaymentDays = table.Column<int>(type: "integer", nullable: true),
                    MinimumOrderInCents = table.Column<long>(type: "bigint", nullable: false),
                    Notes = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    AskJson = table.Column<string>(type: "text", nullable: true),
                    DocumentName = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: true),
                    DocumentType = table.Column<string>(type: "character varying(100)", maxLength: 100, nullable: true),
                    Document = table.Column<byte[]>(type: "bytea", nullable: true),
                    DocumentChecksJson = table.Column<string>(type: "text", nullable: false),
                    OrderText = table.Column<string>(type: "text", nullable: true),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    RespondedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    NoticedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    xmin = table.Column<uint>(type: "xid", rowVersion: true, nullable: false)
                },
                constraints: table => table.PrimaryKey("PK_quotation_bids", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_quotation_bids_QuotationId", schema: "inventory", table: "quotation_bids", column: "QuotationId");
            migrationBuilder.CreateIndex(name: "IX_quotation_bids_TenantId", schema: "inventory", table: "quotation_bids", column: "TenantId");
            migrationBuilder.CreateIndex(name: "IX_quotation_bids_Token", schema: "inventory", table: "quotation_bids", column: "Token", unique: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(name: "quotation_bids", schema: "inventory");
            migrationBuilder.DropTable(name: "quotations", schema: "inventory");
        }
    }
}
