"""Planilha de decisão da frota de três. Executar após budget_three.py (xlsxwriter)."""
import csv

import xlsxwriter

from budget_three import ARCHS, BASE, FILES, amounts, row


def main():
    wb=xlsxwriter.Workbook(FILES/"weekly-budget.xlsx")
    wb.set_properties({"title":"TruckBox | Três caminhões e teto de R$ 210"})
    heading=wb.add_format({"bold":True,"bg_color":"#173B4C","font_color":"white","text_wrap":True,"valign":"vcenter"})
    money=wb.add_format({"num_format":'"R$" #,##0.00'})
    entry=wb.add_format({"bg_color":"#FFF2BC","num_format":"0.000"})
    p=wb.add_worksheet("Premissas")
    p.set_column(0,0,45);p.set_column(1,1,18);p.set_column(2,2,76)
    p.write_row(0,0,["Premissa editável","Valor","Unidade / aplicação"],heading)
    params=[("Câmbio central",6,"BRL por USD"),("Spread central",.03,"Fração"),("Tributos centrais",.08,"Fração"),
            ("Contingência",.05,"Fração do subtotal em BRL"),("Câmbio de choque",6.5,"BRL por USD"),
            ("Spread de choque",.05,"Fração"),("Tributos de choque",.15,"Fração"),("Preço por nó C enxuta",39.90,"BRL final por nó/mês, dois nós para três"),
            ("Multiplicador HERE",1,"Sobre a provisão de cada perfil"),("Multiplicador de IA",1,"Sobre a provisão de cada perfil"),
            ("Adicional mensal",0,"BRL para operação paralela ou gasto contratual adicional"),
            ("Meta total",150,"BRL por mês, três caminhões"),("Teto total",210,"BRL por mês, três caminhões")]
    for i,(name,value,desc) in enumerate(params,1):
        p.write(i,0,name);p.write_number(i,1,value,entry);p.write(i,2,desc)
    p.write(15,0,"Fontes e limites");p.write(15,2,"COST_ANALYSIS_011.md e WEEKLY_ARCHIVE.md na mesma revisão.")
    ws=wb.add_worksheet("Três")
    headers=["Desenho","Perfil","Outros USD","HERE USD","IA USD","Outros BRL","Nós com preço editável",
             "Total central","Total com choque","Por veículo central","Folga teto central","Folga teto choque","Folga meta central"]
    ws.write_row(0,0,headers,heading);ws.set_row(0,32);ws.set_column(0,1,20);ws.set_column(2,12,17)
    i=1
    for a in ARCHS:
        for s in BASE["profiles"]:
            usd,brl,w=amounts(3,a,s)
            nodes=w["nodes"] if a=="C_enxuta" else 0
            local=sum(brl.values())-nodes*39.90
            ws.write_row(i,0,[a,s,sum(usd.values())-usd["here"]-usd["ia"],usd["here"],usd["ia"],local,nodes])
            k=i+1
            us=f"(C{k}+D{k}*Premissas!$B$10+E{k}*Premissas!$B$11)"
            br=f"(F{k}+G{k}*Premissas!$B$9+Premissas!$B$12)"
            for j,rate,spread,tax,regime,fx in ((7,2,3,4,"central",6),(8,6,7,8,"estresse",6.5)):
                expr=f"=ROUNDUP(({us}*Premissas!$B${rate}*(1+Premissas!$B${spread})*(1+Premissas!$B${tax})+{br})*(1+Premissas!$B$5),2)"
                v=row(3,a,s,fx,regime)["total_brl"]
                ws.write_formula(i,j,expr,money,v)
            normal=row(3,a,s,6,"central");stress=row(3,a,s,6.5,"estresse")
            for j,expr,val in [(9,f"=H{k}/3",normal["total_brl"]/3),(10,f"=Premissas!$B$14-H{k}",normal["folga_teto"]),
                               (11,f"=Premissas!$B$14-I{k}",stress["folga_teto"]),(12,f"=Premissas!$B$13-H{k}",normal["folga_meta"])]:
                ws.write_formula(i,j,expr,money,val)
            i+=1
    ws.freeze_panes(1,2);ws.autofilter(0,0,i-1,len(headers)-1)
    for name,source in (("Frotas","weekly-budget.csv"),("Retenção","weekly-retention.csv"),("Sensibilidades","weekly-sensitivity.csv")):
        sheet=wb.add_worksheet(name)
        with (FILES/source).open() as f:
            lines=csv.reader(f);keys=next(lines)
            sheet.write_row(0,0,keys,heading);sheet.set_row(0,32);sheet.set_column(0,len(keys)-1,16)
            for index,values in enumerate(lines,1):
                for j,v in enumerate(values):
                    try: sheet.write_number(index,j,float(v))
                    except ValueError: sheet.write(index,j,v)
        sheet.freeze_panes(1,2);sheet.autofilter(0,0,index,len(keys)-1)
    wb.close()


if __name__=="__main__":
    main()
