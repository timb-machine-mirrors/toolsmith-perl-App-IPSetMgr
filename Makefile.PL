use strict;
use warnings;

use 5.16.0;

use ExtUtils::MakeMaker;
WriteMakefile
(
    NAME          => 'App::IPSetMgr',
    AUTHOR        => 'Bernard Quatermass <toolsmith@quatermass.co.uk>',
    VERSION_FROM  => 'bin/ipsetmgr',
    ABSTRACT_FROM => 'bin/ipsetmgr',
    LICENSE       => 'perl',
    PREREQ_PM     => {
        # Modules from the toolsmith
        'Class::Accessorize'    => 2.3,
        'Getopt::Object'        => 0,
        'File::DirScan'         => 0,
        'File::Watch'           => 0,
        'Proc::Simple::Loop'    => 0,

        # Normal perl modules
        'File::Basename'        => 0,
        'IO::File'              => 0,
        'Pod::Usage'            => 0,
        'Data::Dumper'          => 0,
        'DBI'                   => 0,
        'DBD::SQLite'           => 0,
        'Devel::StackTrace'     => 0,
        'JSON'                  => 0,
        'Module::Pluggable'     => 0,
        'Net::CIDR'             => 0,
        'Net::IP'               => 0,
        'Try::Tiny'             => 0,
        'Time::HiRes'           => 0,

        'IO::Uncompress::AnyUncompress' => 0,
    },
    TEST_REQUIRES => {
        #'Test::More'    => 0,
    },
    BUILD_REQUIRES => {
    },
    EXE_FILES => [
        'bin/ipsetmgr'
    ],
    META_MERGE    => {
        'meta-spec' => { version => 2 },
         resources => {
             repository => {
                 type => 'git',
                 url  => 'https://code.quatermass.co.uk/toolsmith/perl-App-IPSetMgr.git',
                 web  => 'https://code.quatermass.co.uk/toolsmith/perl-App-IPSetMgr',
             },
             bugtracker => {web => 'https://code.quatermass.co.uk/toolsmith/perl-App-IPSetMgr/issues'},
             homepage   => 'https://code.quatermass.co.uk/toolsmith/perl-App-IPSetMgr',
         },
    },

);

# vi: sw=4 et
###############################################################
## End of File
###############################################################
