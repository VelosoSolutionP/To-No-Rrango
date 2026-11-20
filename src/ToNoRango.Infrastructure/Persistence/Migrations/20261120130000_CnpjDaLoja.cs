using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Store CNPJ: the key that matches a dev AI hired in the ZEST Hotel to its store here.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261120130000_CnpjDaLoja")]
    public partial class CnpjDaLoja : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder) =>
            migrationBuilder.AddColumn<string>(
                name: "Cnpj", schema: "establishments", table: "establishments",
                type: "character varying(14)", maxLength: 14, nullable: true);

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.DropColumn(name: "Cnpj", schema: "establishments", table: "establishments");
    }
}
