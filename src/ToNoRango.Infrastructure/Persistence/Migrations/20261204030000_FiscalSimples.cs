using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>CSOSN (Simples Nacional and MEI) has three digits.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261204030000_FiscalSimples")]
    public partial class FiscalSimples : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder) =>
            migrationBuilder.AlterColumn<string>(name: "IcmsCst", schema: "fiscal", table: "product_data", type: "character varying(3)", maxLength: 3, nullable: false,
                oldClrType: typeof(string), oldType: "character varying(2)", oldMaxLength: 2);

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.AlterColumn<string>(name: "IcmsCst", schema: "fiscal", table: "product_data", type: "character varying(2)", maxLength: 2, nullable: false,
                oldClrType: typeof(string), oldType: "character varying(3)", oldMaxLength: 3);
    }
}
