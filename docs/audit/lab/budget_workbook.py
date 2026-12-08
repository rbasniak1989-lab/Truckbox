"""Planilha com fórmulas recalculáveis e resultados em cache para leitores sem Excel."""
from datetime import datetime

import xlsxwriter

from budget_brl import cost, five_options, quote


def save(path, p, rows):
    wb = xlsxwriter.Workbook(path)
    wb.set_properties({"title": "TruckBox · Orçamento de infraestrutura",
                       "created": datetime(2026,12,8), "author": "Codex"})
    title = wb.add_format({"bold":True,"font_size":16,"font_color":"#14384B"})
    header = wb.add_format({"bold":True,"bg_color":"#164A57","font_color":"white","text_wrap":True,"valign":"vcenter"})
    money = wb.add_format({"num_format":'"R$" #,##0.00;[Red]-"R$" #,##0.00'})
    dollar = wb.add_format({"num_format":'"US$" #,##0.0000'})
    number = wb.add_format({"num_format":"0.0000"})
    def editable(fmt):
        return wb.add_format({"num_format":fmt,"bg_color":"#FFF1CC","font_color":"#684D00"})
    ibrl, ipct, ireal = editable("0.00"), editable("0.0%"), editable("0.0000")
    inputs=wb.add_worksheet("Entradas")
    inputs.set_column("A:A",39)
    inputs.set_column("B:B",17)
    inputs.set_column("C:C",104)
    inputs.write("A1","TruckBox · Orçamento de infraestrutura",title)
    inputs.write_row("A3",["Parâmetro","Valor editável","Aplicação"],header)
    parameters=[
        ("Câmbio de planejamento",p["reference_fx"],ireal,"BRL/USD. Altera a aba Escalas e o detalhamento de cinco."),
        ("Spread",p["spread"],ipct,"Aplicado às linhas em USD."),
        ("Tributos efetivos sobre importados",p["tax"],ipct,"Hipótese de orçamento sobre o valor convertido com spread. Substituir pela fatura."),
        ("Contingência dentro da previsão",p["reserve"],ipct,"Aplica-se ao custo convertido e às linhas já em reais."),
        ("Meta por caminhão",p["goal_brl_per_truck"],ibrl,"R$ 50. Mantém margem até o teto."),
        ("Teto por caminhão",p["limit_brl_per_truck"],ibrl,"R$ 70. Requisito do operador."),
        ("Multiplicador da linha HERE",1,ireal,"1 usa a provisão do modelo. Para mínimos e novas tarifas, editar budget-inputs.json."),
    ]
    for i,(name,value,fmt,note) in enumerate(parameters,3):
        inputs.write(i,0,name); inputs.write(i,1,value,fmt); inputs.write(i,2,note)
    for i,fx in enumerate(p["fx_points"],11):
        inputs.write(i,0,"Câmbio de sensibilidade"); inputs.write(i,1,fx,ireal)
    inputs.write("A18","Escopo",header)
    inputs.write("A19","Infraestrutura e serviços. Conectividade do caminhão, CAPEX e mão de obra ficam em contas separadas.")
    inputs.write("A20","Volumes, franquias, preços e perfis ficam em lab/budget-inputs.json. Regere para alterar esses itens.")
    inputs.write("A21","Base de 30 dias, choque combinado de 31. Há dados de campo de um veículo. As demais frotas e preços HERE são cenários.")
    inputs.freeze_panes(3,0)
    inputs.data_validation("B4",{"validate":"decimal","criteria":">","value":0})
    inputs.data_validation("B5:B7",{"validate":"decimal","criteria":">=","value":0})

    def summary(name, source, fixed):
        sh=wb.add_worksheet(name)
        cols=["Arq.","Perfil","Caminhões","Câmbio","USD outros","USD HERE","Custos BRL",
              "Total BRL","R$/veículo","Margem até meta / frota","Margem até teto / frota",
              "Marginal R$ / +1","Situação","USD outros N−1","USD HERE N−1","BRL N−1"]
        sh.write_row("A1",cols,header); sh.set_row(0,32)
        sh.freeze_panes(1,3); sh.set_column(0,0,8); sh.set_column(1,1,14); sh.set_column(2,15,17)
        for r,row in enumerate(source,1):
            n,a,s,fx=row["caminhoes"],row["arquitetura"],row["perfil"],row["cambio"]
            usd,brl,_=quote(n,a,s,p)
            prev_u,prev_b=quote(n-1,a,s,p)[:2] if n>1 else ({},{})
            line=r+1; sh.write_row(r,0,[a,s,n])
            fxcell="Entradas!$B$4" if fixed else f"Entradas!$B${12+p['fx_points'].index(fx)}"
            sh.write_formula(r,3,"="+fxcell,number,fx)
            sh.write_number(r,4,sum(usd.values())-usd["here"],dollar)
            sh.write_number(r,5,usd["here"],dollar); sh.write_number(r,6,sum(brl.values()),money)
            def amount(u,h,b):
                return (f"ROUNDUP((({u}{line}+{h}{line}*Entradas!$B$10)*D{line}*(1+Entradas!$B$5)"
                        f"*(1+Entradas!$B$6)+{b}{line})*(1+Entradas!$B$7),2)")
            sh.write_formula(r,7,"="+amount("E","F","G"),money,row["total_brl"])
            sh.write_formula(r,8,f"=H{line}/C{line}",money,row["por_caminhao_brl"])
            sh.write_formula(r,9,f"=C{line}*Entradas!$B$8-H{line}",money,row["margem_meta_frota_brl"])
            sh.write_formula(r,10,f"=C{line}*Entradas!$B$9-H{line}",money,row["margem_teto_frota_brl"])
            sh.write_formula(r,11,f"=H{line}-"+amount("N","O","P"),money,row["marginal_brl"])
            sh.write_formula(r,12,f'=IF(J{line}>=0,"meta",IF(K{line}>=0,"reserva","excede"))',None,row["faixa"])
            sh.write_row(r,13,[sum(prev_u.values())-prev_u.get("here",0),prev_u.get("here",0),sum(prev_b.values())])
        sh.autofilter(0,0,len(source),12); sh.set_column(13,15,14,None,{"hidden":True})
        sh.conditional_format(1,10,len(source),10,{"type":"cell","criteria":"<","value":0,
            "format":wb.add_format({"bg_color":"#F9D7CF","font_color":"#8E2913"})})
    scope=[r for r in rows if r["cambio"]==p["reference_fx"]]
    if not scope:
        from budget_brl import evaluate
        scope=[evaluate(n,a,s,p["reference_fx"],p) for a in "ABC" for s in p["profiles"] for n in p["fleet_sizes"]]
    summary("Escalas",scope,True); summary("Sensibilidade",rows,False)
    d=wb.add_worksheet("Cinco itens")
    d.write_row("A1",["Arq.","Perfil","Item","Moeda","Valor original","BRL antes de reserva"],header)
    d.freeze_panes(1,2); d.set_column("A:B",14); d.set_column("C:C",29); d.set_column("D:F",21)
    r=1
    for arch in "ABC":
        for profile in p["profiles"]:
            usd,brl,_=quote(5,arch,profile,p)
            for currency,items in (("USD",usd),("BRL",brl)):
                for item,value in items.items():
                    d.write_row(r,0,[arch,profile,item,currency,value])
                    line=r+1; expr=f"E{line}"
                    if item=="here": expr+="*Entradas!$B$10"
                    if currency=="USD": expr+="*Entradas!$B$4*(1+Entradas!$B$5)*(1+Entradas!$B$6)"
                    effective=p["reference_fx"]*(1+p["spread"])*(1+p["tax"]) if currency=="USD" else 1
                    d.write_formula(r,5,"="+expr,money,value*effective); r+=1
    d.autofilter(0,0,r-1,5)
    stress=wb.add_worksheet("Choque fiscal")
    stress.write_row("A1",["B · cinco veículos","Câmbio","Spread","Tributos","Total BRL","Folga no teto BRL"],header)
    stress.set_column("A:A",24); stress.set_column("B:F",17)
    for i,s in enumerate(p["profiles"],1):
        line=i+1; u,b,_=quote(5,"B",s,p); tax={**p,"spread":0.05,"tax":0.15}
        v=cost(u,b,6.5,tax)
        stress.write(i,0,s); stress.write(i,1,6.5,ireal);stress.write(i,2,.05,ipct);stress.write(i,3,.15,ipct)
        others=sum(u.values())-u["here"]
        expr=f"=ROUNDUP((({others}+{u['here']}*Entradas!$B$10)*B{line}*(1+C{line})*(1+D{line})+{sum(b.values())})*(1+Entradas!$B$7),2)"
        stress.write_formula(i,4,expr,money,v);stress.write_formula(i,5,f"=5*Entradas!$B$9-E{line}",money,5*p["limit_brl_per_truck"]-v)
    options=wb.add_worksheet("Opções para cinco")
    options.write_row("A1",["Opção","Perfil","USD sem HERE","USD HERE","BRL local",
                            "Total na referência","Total com choque fiscal e cambial"],header)
    options.set_row(0,34); options.freeze_panes(1,2)
    options.set_column(0,0,34); options.set_column(1,6,22)
    for i,v in enumerate(five_options(p),1):
        line=i+1
        options.write_row(i,0,[v["variante"],v["perfil"],v["usd"]-v["here_usd"],v["here_usd"],v["brl"]])
        for col,factor,val in ((5,"Entradas!$B$4*(1+Entradas!$B$5)*(1+Entradas!$B$6)",v["normal_brl"]),
                               (6,"6.5*1.05*1.15",v["estresse_brl"])):
            expr=f"=ROUNDUP(((C{line}+D{line}*Entradas!$B$10)*{factor}+E{line})*(1+Entradas!$B$7),2)"
            options.write_formula(i,col,expr,money,val)
    options.autofilter(0,0,i,6)
    wb.close()
