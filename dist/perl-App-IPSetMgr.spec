Name:           perl-App-IPSetMgr
Version:        1.5.0
Release:        1%{?dist}
Summary:        Tool for managing IP/CIDR sets

License:        Perl Artistic License
URL:            https://code.quatermass.co.uk/toolsmith/perl-App-IPSetMgr
Source0:        perl-App-IPSetMgr-%{version}.tgz

BuildArch:      noarch
# Correct for lots of packages, other common choices include eg. Module::Build
BuildRequires:  perl(ExtUtils::MakeMaker)

# TODO: work out if we have a simpler baseline (5.16 maybe ?)
Requires:       perl(:MODULE_COMPAT_%(eval "`%{__perl} -V:version`"; echo $version))

# From the toolsmith collection
Requires:       perl(Class::Accessorize)
Requires:       perl(Getopt::Object)
Requires:       perl(File::DirScan)
Requires:       perl(Proc::Simple::Loop)
Requires:       perl(File::Watch)

# and general core and others
Requires:       perl(Class::Accessor)
Requires:       perl(Pod::Usage)
Requires:       perl(File::Basename)
Requires:       perl(IO::File)
Requires:       perl(Pod::Usage)
Requires:       perl(Data::Dumper)
Requires:       perl(DBI)
Requires:       perl(DBD::SQLite)
Requires:       perl(Devel::StackTrace)
Requires:       perl(JSON)
Requires:       perl(Module::Pluggable)
Requires:       perl(Net::CIDR)
Requires:       perl(Net::IP)
Requires:       perl(Time::HiRes)
Requires:       perl(IO::Uncompress::AnyUncompress)

%{?perl_default_filter}

%description
Tool for managing IP/CIDR sets

%prep
%autosetup


%build
# Remove OPTIMIZE=... from noarch packages (unneeded)
%{__perl} Makefile.PL INSTALLDIRS=vendor
make %{?_smp_mflags}

%install
rm -rf $RPM_BUILD_ROOT
make pure_install DESTDIR=$RPM_BUILD_ROOT
find $RPM_BUILD_ROOT -type f -name .packlist -exec rm -f {} ';'
# Remove the next line from noarch packages (unneeded)
find $RPM_BUILD_ROOT -depth -type d -exec rmdir {} 2>/dev/null ';'
%{_fixperms} $RPM_BUILD_ROOT/*


%check
make test


%files
%doc
# For noarch packages: vendorlib
%{perl_vendorlib}/*
%{_mandir}/man3/*.3*
# and for the utility
%{_bindir}/*
%{_mandir}/man1/*.1*

%changelog
* Sun Aug  3 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.5.0-1
- Add dummy mode for consumers
- Add new NMH consumer
- Make ASN absence a warning

* Fri Jul 18 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.4.1-1
- Get correct test to determine displayable filename on bulkloads

* Thu Jul 17 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.4-1
- Improve ASN load to use internal --source tagging for addition/removal
- Incorporate IO::Compress to allow automatic reading of compressed files

* Wed Jul 16 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.3-1
- remove last vestiges of queue references
- adjust Makefile.PL to use correct EXE ref

* Sun Jul 13 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.2-1
- Added IPSetsDummy and NFTables consumers

* Sat Jul 12 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.1-1
- Updated provider/consumer definitions, composite commands implemented.

* Sun Jun 15 2025 Bernard Quatermass <toolsmith@quatermass.co.uk>> - 1.0-1
- First spec build


# vi: sw=4 et
###############################################################
## End of File
################################################################
