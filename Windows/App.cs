using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using static BrandDesk.UI;
using Microsoft.VisualBasic.FileIO;

namespace BrandDesk {
    static class UI {
        public const string Ink="#20233B", Grey="#68708A", Purple="#5746D9", Paper="#F4F5FA", Navy="#181B2F";
        public static Brush Paint(string hex) => (Brush)new BrushConverter().ConvertFromString(hex);
        public static TextBlock Txt(string value,double size=14,string color=Ink,bool bold=false) =>
            new TextBlock {Text=value,FontSize=size,Foreground=Paint(color),FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,
                VerticalAlignment=VerticalAlignment.Center,TextTrimming=TextTrimming.CharacterEllipsis};
        public static Border Box(UIElement child,string bg="White",double pad=12,double radius=12) =>
            new Border {Child=child,Background=Paint(bg),CornerRadius=new CornerRadius(radius),Padding=new Thickness(pad)};
        public static Button Btn(string name,Action action,string bg=Paper,string fg=Ink){
            var frame=new FrameworkElementFactory(typeof(Border));
            frame.SetValue(Border.CornerRadiusProperty,new CornerRadius(8));
            frame.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Control.BackgroundProperty));
            frame.SetValue(Border.PaddingProperty,new TemplateBindingExtension(Control.PaddingProperty));
            var content=new FrameworkElementFactory(typeof(ContentPresenter));
            content.SetValue(FrameworkElement.HorizontalAlignmentProperty,HorizontalAlignment.Center);
            content.SetValue(FrameworkElement.VerticalAlignmentProperty,VerticalAlignment.Center);
            frame.AppendChild(content);
            var btn=new Button {Content=name,Background=Paint(bg),Foreground=Paint(fg),Padding=new Thickness(14,9,14,9),
                FontSize=14,FontWeight=FontWeights.SemiBold,Margin=new Thickness(3),Cursor=System.Windows.Input.Cursors.Hand,
                Template=new ControlTemplate(typeof(Button)){VisualTree=frame}};
            btn.MouseEnter+=(s,e)=>btn.Opacity=.78; btn.MouseLeave+=(s,e)=>btn.Opacity=1;
            btn.GotKeyboardFocus+=(s,e)=>btn.Opacity=.78; btn.LostKeyboardFocus+=(s,e)=>btn.Opacity=1;
            btn.Click+=(s,e)=>{try {action();} catch(Exception ex){Warn(ex);}};
            return btn;
        }
        public static void Warn(Exception ex) => MessageBox.Show(ex.Message,"BrandDesk",MessageBoxButton.OK,MessageBoxImage.Warning);
        public static void Put(DockPanel parent,UIElement child,Dock side=Dock.Top){
            DockPanel.SetDock(child,side);parent.Children.Add(child);
        }
        public static TextBox Field(string value="") => new TextBox {Text=value,FontSize=15,Padding=new Thickness(10,8,10,8),
            Foreground=Paint(Ink),BorderBrush=Paint("#D9DCE9"),VerticalContentAlignment=VerticalAlignment.Center};
        public static T WithMargin<T>(this T ui,Thickness margin) where T:FrameworkElement {ui.Margin=margin;return ui;}
    }

    sealed class Dashboard:Window {
        readonly Store store;
        readonly StackPanel sidebar=new StackPanel(), rows=new StackPanel();
        readonly TextBox search=Field();
        readonly TextBlock heading=Txt("All profiles",28,Ink,true);
        readonly DispatcherTimer timer=new DispatcherTimer { Interval=TimeSpan.FromSeconds(2) };
        readonly string[] groups={"All profiles","Running","Archived"};
        int group;
        HashSet<Guid> running=new HashSet<Guid>();
        public Dashboard(Store data){
            store=data; Title="BrandDesk"; Width=1050; Height=680; MinWidth=830; MinHeight=510;
            WindowStartupLocation=WindowStartupLocation.CenterScreen; Background=Paint(Paper);
            var main=new DockPanel();Content=main;
            var nav=new DockPanel {Width=211,Background=Paint(Navy)};
            Put(main,nav,Dock.Left);
            Put(nav,Txt("◈  BrandDesk",23,"White",true).WithMargin(new Thickness(22,28,0,4)));
            Put(nav,Txt(AutoUpdate.VersionLabel,11,"#B1B5D1").WithMargin(new Thickness(22,0,0,32)));
            Put(nav,Txt("WORKSPACE",11,"#B1B5D1",true).WithMargin(new Thickness(24,0,0,12)));
            Put(nav,Txt("Saved on this PC",13,"#B1B5D1").WithMargin(new Thickness(24,20,0,24)),Dock.Bottom);
            Put(nav,Btn("How it works",()=>MessageBox.Show(this,
                "Create a profile and open it. Sign in manually in ClearCote. The handle is a label, so check the active account before posting. Choose Desktop or Android when editing a profile; device changes apply after closing and reopening its browser.\n\nClose requests that all windows for that brand close. Save drafts first. Browser data stays on this PC. Archive hides the profile until restored. Delete removes it and sends its browser data to the Recycle Bin.\n\nQuitting BrandDesk leaves open browsers running.","BrandDesk"),Navy,"White"),Dock.Bottom);
            Put(nav,Btn("Export all profiles",()=>ExportSettings(),Navy,"White"),Dock.Bottom);
            Put(nav,Btn("Import profiles",ImportSettings,Navy,"White"),Dock.Bottom);
            Put(nav,sidebar.WithMargin(new Thickness(11,0,11,0)));
            var body=new DockPanel {Margin=new Thickness(26,21,26,15)};Put(main,body);
            var top=new DockPanel();
            Put(top,Btn("+  New profile",()=>Edit(new Brand {Color=store.All.Count()%Brand.Colors.Length},true),Purple,"White"),Dock.Right);
            Put(top,heading); Put(body,top);
            Put(body,Txt("TikTok   /   ClearCote",14,Grey).WithMargin(new Thickness(0,3,0,22)));
            var find=new DockPanel();
            Put(find,Btn("Clear",()=>search.Clear(),"White"),Dock.Right);
            Put(find,Txt("Search",13,Grey,true).WithMargin(new Thickness(0,0,12,0)),Dock.Left);
            search.ToolTip="Search brand names or handles";
            Put(find,search);Put(body,find.WithMargin(new Thickness(0,0,0,16)));
            Put(body,new ScrollViewer{Content=rows,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
            search.TextChanged+=(s,e)=>Render();
            var bridge=new Bridge(store.Root,store,(brand,page)=>{
                BrowserLauncher.Open(store,brand,destination:page);
                Sync(true);
            },brand=>running.Contains(brand.Id)?"running":brand.Pid==0?"closed":"background");
            timer.Tick+=(s,e)=>{try {Sync();if(IsEnabled) bridge.Poll();CheckUpdate();} catch(Exception ex){timer.Stop();Warn(ex);}};
            Closed+=(s,e)=>timer.Stop();
            Sync(true);CheckUpdate();timer.Start();
        }
        void CheckUpdate(){
            _=AutoUpdate.Check(message=>Dispatcher.Invoke(()=>{
                var result=MessageBox.Show(this,message,"Automatic update",MessageBoxButton.YesNo,MessageBoxImage.Information);
                if(result==MessageBoxResult.Yes) Close();
            }));
        }
        void Sync(bool force=false){
            var set=new HashSet<Guid>();
            foreach(var b in store.All){
                if(b.Pid>0 && !BrowserLauncher.Running(b,store.Folder(b))){
                    b.Pid=0;b.StartTicks=0;store.Save(b);force=true;
                } else if(b.Pid>0 && BrowserLauncher.Visible(b,store.Folder(b))) set.Add(b.Id);
                var location=BrowserLauncher.Location(store.Folder(b));
                if(location!=null){
                    var country=(location.country??"").ToUpperInvariant();
                    if(country.Length!=2 || country.Any(c=>c<'A'||c>'Z')) country="";
                    var ip=(location.ip??"");if(ip.Length>64) ip=ip.Substring(0,64);
                    var unavailable=!string.IsNullOrEmpty(location.error);
                    if(b.ProxyCountry!=country || b.ProxyIP!=ip || b.ProxyLocationError!=unavailable){
                        b.ProxyCountry=country;b.ProxyIP=ip;b.ProxyLocationError=unavailable;store.Save(b);force=true;
                    }
                }
            }
            if(force || !running.SetEquals(set)){running=set;Render();}
        }
        void Render(){
            sidebar.Children.Clear();rows.Children.Clear();
            var all=store.All.ToList();
            bool Show(Brand b,int i)=>i==0?!b.Archived:i==1?running.Contains(b.Id):b.Archived;
            for(int i=0;i<groups.Length;i++){
                int g=i;
                var btn=Btn(groups[i]+"   "+all.Count(b=>Show(b,g)),()=>{group=g; search.Clear();Render();},group==i?Purple:Navy,"White");
                btn.Height=42;sidebar.Children.Add(btn);
            }
            heading.Text=groups[group];
            foreach(var b in all.Where(x=>Show(x,group)&&x.Matches(search.Text))) rows.Children.Add(Card(b));
            if(rows.Children.Count==0){
                var empty=new StackPanel {HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(0,46,0,46)};
                bool first=group==0 && search.Text.Length==0;
                empty.Children.Add(Txt("◈",52,Purple,true).WithMargin(new Thickness(0,0,0,10)));
                empty.Children.Add(Txt(first?"Add your first brand":search.Text.Length>0?"No matching profiles":group==1?"No browsers running":"No archived profiles",21,Ink,true));
                if(first){
                    empty.Children.Add(Txt("Each brand gets a separate ClearCote profile on this PC.",14,Grey).WithMargin(new Thickness(0,10,0,18)));
                    empty.Children.Add(Btn("Create profile",()=>Edit(new Brand(),true),Purple,"White"));
                }
                foreach(FrameworkElement item in empty.Children) item.HorizontalAlignment=HorizontalAlignment.Center;
                rows.Children.Add(Box(empty));
            }
        }
        void ExportSettings(Guid? id=null){
            var bytes=store.ExportSettings(id);
            var dialog=new Microsoft.Win32.SaveFileDialog{
                Title=id.HasValue?"Export profile settings only":"Export all settings including archived profiles",
                FileName=id.HasValue?"BrandDesk-profile.json":"BrandDesk-profiles.json",
                Filter="BrandDesk settings (*.json)|*.json",DefaultExt=".json",OverwritePrompt=true};
            if(dialog.ShowDialog(this)!=true) return;
            string path=Path.GetFullPath(dialog.FileName);
            if(path.StartsWith(store.Root+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                throw new IOException("Choose a folder outside BrandDesk data.");
            string tmp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
            try {
                File.WriteAllBytes(tmp,bytes);
                if(File.Exists(path)) File.Replace(tmp,path,null); else File.Move(tmp,path);
            } finally {if(File.Exists(tmp)) File.Delete(tmp);}
            MessageBox.Show(this,"Settings saved. Transfer the JSON file and choose Import profiles on the other computer. Sign in again there.","BrandDesk");
        }
        void ImportSettings(){
            var dialog=new Microsoft.Win32.OpenFileDialog{Title="Import profiles (existing names will be skipped)",Filter="BrandDesk settings (*.json)|*.json"};
            if(dialog.ShowDialog(this)!=true) return;
            if(new FileInfo(dialog.FileName).Length>4194304) throw new IOException("Choose a settings file up to 4 MB.");
            int added=store.ImportSettings(File.ReadAllBytes(dialog.FileName),out int skipped);
            group=0;search.Clear();Sync(true);
            MessageBox.Show(this,"Added "+added+". Skipped "+skipped+" matching names. Archived profiles stay in Archived. Sign in to each new profile in ClearCote.","BrandDesk");
        }
        void DeleteProfile(Brand b){
            timer.Stop();
            try {
                if(MessageBox.Show(this,"Delete “"+b.Name+"” from BrandDesk?\n\nIts local ClearCote data, including sign-ins, will move to the Recycle Bin. Your TikTok account is unaffected. Use Archive if you want to restore the profile in BrandDesk.",
                    "Delete profile",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)!=MessageBoxResult.Yes) return;
                store.Delete(b.Id,folder=>FileSystem.DeleteDirectory(folder,UIOption.OnlyErrorDialogs,
                    RecycleOption.SendToRecycleBin,UICancelOption.ThrowException));
            } finally {
                timer.Start();
                Sync(true);
            }
        }
        Border Card(Brand b){
            bool live=running.Contains(b.Id);
            var content=new StackPanel();
            var top=new DockPanel();
            var avatar=Box(Txt(b.Initials,18,"White",true),b.Tint,0);
            avatar.Width=avatar.Height=48;avatar.Margin=new Thickness(0,0,14,0);
            ((TextBlock)avatar.Child).HorizontalAlignment=HorizontalAlignment.Center;
            Put(top,avatar,Dock.Left);
            Put(top,Btn("Edit",()=>Edit(b,false)),Dock.Right);
            Put(top,Btn("Export",()=>ExportSettings(b.Id)),Dock.Right);
            if(b.Pid==0) Put(top,Btn("Delete…",()=>DeleteProfile(b),"#FFF0F1","#AC223B"),Dock.Right);
            if(b.Pid==0) Put(top,Btn(b.Archived?"Restore":"Archive",()=>{
                b.Archived=!b.Archived;b.Pid=0;b.StartTicks=0;store.Save(b);Sync(true);
            }),Dock.Right);
            var title=new StackPanel {VerticalAlignment=VerticalAlignment.Center};
            title.Children.Add(Txt(b.Name,17,Ink,true));title.Children.Add(Txt(b.Label,13,Grey));
            var location=Txt(b.LocationLabel,12,Grey);location.ToolTip=string.IsNullOrEmpty(b.ProxyIP)?"Current browser exit location":b.ProxyIP;
            title.Children.Add(location);
            Put(top,title);content.Children.Add(top);
            var bottom=new DockPanel {Margin=new Thickness(0,12,0,0)};
            if(!b.Archived) Put(bottom,Btn(live?"Focus":"Open",()=>{BrowserLauncher.Open(store,b); Sync(true);},Purple,"White"),Dock.Right);
            if(!b.Archived) Put(bottom,Btn("Log in",()=>{BrowserLauncher.Open(store,b,destination:3);Sync(true);}),Dock.Right);
            if(live){
                Put(bottom,Btn("Close",()=>{
                    if(MessageBox.Show(this,"Close all ClearCote windows for "+b.Name+"? Save any drafts first.","Close browser",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes) BrowserLauncher.Close(store,b);
                    Sync(true);
                }),Dock.Right);
                Put(bottom,Btn("Start page",()=>{BrowserLauncher.Open(store,b,true); Sync(true);}),Dock.Right);
            }
            Put(bottom,Txt(live?"●  Running":b.Archived?"Archived":b.Pid!=0?"ClearCote in background":"●  Closed",13,live?"#13764D":Grey,true).WithMargin(new Thickness(0,0,15,0)),Dock.Left);
            Put(bottom,Txt(b.Page+" · "+b.DeviceLabel+"    ·    "+b.LastLabel,13,Grey));
            content.Children.Add(bottom);
            return Box(content,"White",16).WithMargin(new Thickness(0,0,6,12));
        }
        void Edit(Brand b,bool create){
            var form=new StackPanel {Margin=new Thickness(26)};
            var dialog=new Window {Title=create?"New profile":"Edit profile",Owner=this,WindowStartupLocation=WindowStartupLocation.CenterOwner,
                Width=448,SizeToContent=SizeToContent.Height,ResizeMode=ResizeMode.NoResize,Content=form,Background=Brushes.White,ShowInTaskbar=false};
            form.Children.Add(Txt(dialog.Title,23,Ink,true));
            void Add(string label,Control field){
                form.Children.Add(Txt(label,13,Ink,true).WithMargin(new Thickness(0,15,0,6)));
                form.Children.Add(field);
            }
            var name=Field(b.Name);name.MaxLength=60; Add("Brand name",name);
            var handle=Field(b.Handle); Add("TikTok handle (optional label)",handle);
            var proxy=Field(b.Proxy); Add("Proxy string (optional)",proxy);
            proxy.ToolTip="host:port:user:pass or http://user:pass@host:port. Saving a running profile changes its exit IP without closing the session.";
            var device=new ComboBox {ItemsSource=Brand.DeviceLabels,SelectedIndex=Array.IndexOf(Brand.Devices,b.Device),Padding=new Thickness(9),FontSize=14};
            Add("Device profile",device);
            device.ToolTip="Android uses a persistent mobile identity. Close and reopen the browser after changing this setting.";
            var page=new ComboBox {ItemsSource=Brand.Pages,SelectedIndex=b.Destination,Padding=new Thickness(9),FontSize=14};
            Add("Open to",page);
            var colors=new ComboBox {Padding=new Thickness(9),FontSize=14};
            var labels=new[]{"Violet","Teal","Pink","Orange","Blue","Purple","Indigo","Green"};
            for(int i=0;i<labels.Length;i++) colors.Items.Add(Txt("●   "+labels[i],14,Brand.Colors[i],true));
            colors.SelectedIndex=b.Color;Add("Color",colors);
            form.Children.Add(Txt("Sign in directly in ClearCote when you open the profile.",13,Grey).WithMargin(new Thickness(0,16,0,12)));
            var footer=new StackPanel {Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
            var cancel=Btn("Cancel",()=>dialog.Close());cancel.IsCancel=true;footer.Children.Add(cancel);
            var save=Btn("Save profile",()=>{
                var updated=create?b:store.All.Single(x=>x.Id==b.Id);
                updated.Name=name.Text; updated.Handle=handle.Text; updated.Proxy=proxy.Text;
                updated.Color=colors.SelectedIndex; updated.Destination=page.SelectedIndex;
                updated.Device=Brand.Devices[device.SelectedIndex];
                store.Save(updated);
                if(updated.Pid>0) BrowserLauncher.SetProxy(store.Folder(updated),updated.Proxy);
                dialog.DialogResult=true;
            },Purple,"White");
            save.IsDefault=true;footer.Children.Add(save);form.Children.Add(footer);
            dialog.Loaded+=(s,e)=>name.Focus();
            if(dialog.ShowDialog()==true){if(create){group=0;search.Clear();}Sync(true);}
        }
    }
    static class Program {
        [STAThread] public static void Main(){
            using(var single=new Mutex(true,@"Local\BrandDesk.ProfileDashboard",out bool first)){
                if(!first){MessageBox.Show("BrandDesk is already running. Look for it on the taskbar.","BrandDesk");return;}
                try {
                    var app=new Application();
                    var data=new Store(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"BrandDesk"));
                    app.Run(new Dashboard(data));
                } catch(Exception ex){Warn(ex);}
            }
        }
    }
}
